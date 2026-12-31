//
//  DataController.swift
//  Bonsai
//
//  Created by Rafael Soh on 3/6/22.
//

import CloudKit
import Combine
import CoreData
import CryptoKit
import Foundation
import Network
import os
import SwiftUI
import WidgetKit

@available(iOS 16, *)
enum CustomError: Swift.Error, CustomLocalizedStringResourceConvertible {
    case notFound,
         coreDataSave,
         storeUnavailable,
         unknownId(id: String),
         unknownError(message: String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case let .unknownError(message): return "An unknown error occurred: \(message)"
        case let .unknownId(id): return "No category with an ID matching: \(id)"
        case .notFound: return "Category not found"
        case .coreDataSave: return "Dime couldn't save your changes"
        case .storeUnavailable: return "Dime couldn't open your data. Open Dime and try again."
        }
    }
}

/// A value one thread writes and another reads, such as an answer that may arrive after its waiter gave up.
final class LockedValue<Value> {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func get() -> Value {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set(_ newValue: Value) {
        lock.lock()
        value = newValue
        lock.unlock()
    }
}

/// Changes made on this device that no successful iCloud export has covered yet. Kept across launches: the case it
/// exists for, iCloud full for months (support emails from 2.1.3), spans many of them, and until something says so
/// the person believes iCloud has a copy.
struct UploadBacklog: Codable, Equatable {
    /// Failing exports that aren't for want of a network get a day before the person is told.
    static let failingDelay: TimeInterval = 24 * 60 * 60
    /// With no export failure at all, mirroring may simply not have run yet, so this waits longer.
    static let silentDelay: TimeInterval = 72 * 60 * 60
    /// How often the person is reminded while it lasts. Settings shows it the whole time.
    static let reminderInterval: TimeInterval = 7 * 24 * 60 * 60

    /// The oldest change made here that no successful export has covered.
    var pendingSince: Date?
    /// The newest such change, so an export that started before it doesn't clear it.
    var latestChange: Date?
    /// Domain and code of the last failed export, nil once one succeeds.
    var lastFailure: String?
    var isQuotaExceeded = false
    var isNetworkFailure = false
    var lastAlerted: Date?

    mutating func changeSaved(at date: Date) {
        if pendingSince == nil {
            pendingSince = date
        }
        latestChange = max(latestChange ?? date, date)
    }

    mutating func exportSucceeded(startedAt start: Date) {
        if let latestChange, latestChange > start {
            // Saved while this export ran, so possibly not in it. What's left is no older than the export's start.
            pendingSince = start
        } else {
            pendingSince = nil
            latestChange = nil
            lastAlerted = nil
        }

        lastFailure = nil
        isQuotaExceeded = false
        isNetworkFailure = false
    }

    mutating func exportFailed(at date: Date, failure: String, quotaExceeded: Bool, network: Bool) {
        // CloudKit retries what's waiting each launch, so a failure means changes are waiting even if none was seen.
        if pendingSince == nil {
            pendingSince = date
        }

        lastFailure = failure
        isQuotaExceeded = quotaExceeded
        isNetworkFailure = network
    }

    /// iCloud is full, or changes have waited long enough for a reason other than being offline.
    func needsAttention(now: Date) -> Bool {
        guard let pendingSince else {
            return false
        }

        // A partial failure can name both; a full iCloud won't clear by coming back online.
        if isQuotaExceeded {
            return true
        }

        if isNetworkFailure {
            return false
        }

        return now.timeIntervalSince(pendingSince) >= (lastFailure == nil ? Self.silentDelay : Self.failingDelay)
    }

    func shouldAlert(now: Date) -> Bool {
        guard needsAttention(now: now) else {
            return false
        }

        guard let lastAlerted else {
            return true
        }

        return now.timeIntervalSince(lastAlerted) >= Self.reminderInterval
    }
}

/// Whether what's here can be trusted to be everything iCloud has, so a restore can't add a row that's still on its
/// way. A restore matches by id against this store alone, and nothing removes duplicates afterwards.
struct RestoreReadiness: Equatable {
    /// What this store has had from iCloud. Kept between launches, and while sync is off.
    enum ImportState: String {
        /// It never synced, so nothing in iCloud came from it or belongs in it.
        case never
        /// It started syncing, or its account went away and CloudKit may have emptied it, with no import since.
        case incomplete
        /// An import from this account has finished.
        case imported

        /// What this launch starts from. Versions before 3.2.5 kept only the date of the last sync. A device that
        /// has one counts as filled: iCloud often runs no import when nothing changed, so waiting for one could
        /// keep it from ever restoring.
        static func atLaunch(stored: String?, lastSynced: Date?) -> ImportState {
            stored.flatMap(ImportState.init(rawValue:)) ?? (lastSynced == nil ? .never : .imported)
        }
    }

    enum Answer: Equatable {
        case ready
        /// Entries may still be on their way.
        case waiting
        /// Sync is off and was turned off before the store was full, or nobody is signed in to iCloud. A restore is
        /// safe for as long as it stays that way; after that, iCloud can bring the same entries a second time.
        case mayDuplicate
    }

    var isSyncEnabled: Bool
    var isMirroring: Bool
    /// iCloud says that nobody is signed in, or that it's restricted. No import can come, so there's nothing to wait for.
    var hasNoAccount = false
    var importState: ImportState
    /// With the account, setup or the last import. A failed upload doesn't count: a full iCloud still delivers.
    var hasIncomingProblem = false
    /// Setting up or importing right now.
    var isReceiving = false
    var hasImportedThisLaunch = false
    var hasSetUpThisLaunch = false
    /// Sync has had its minute to start an import, see `RecurringGenerationGate`.
    var isGateOpen = false

    var answer: Answer {
        guard isMirroring else {
            switch importState {
            case .never: return .ready
            case .imported where !isSyncEnabled: return .ready
            case .incomplete where !isSyncEnabled: return .mayDuplicate
            case .imported, .incomplete: return hasNoAccount ? .mayDuplicate : .waiting
            }
        }

        guard !hasIncomingProblem, !isReceiving else {
            return .waiting
        }

        // CloudKit often runs no import at all when nothing changed in iCloud, so waiting for one this launch would
        // leave healthy devices unable to restore. A store this account already filled is enough then.
        let isSettled = hasImportedThisLaunch || (hasSetUpThisLaunch && importState == .imported && isGateOpen)
        return isSettled ? .ready : .waiting
    }
}

final class CloudSyncStatus: ObservableObject {
    /// Shown once per stall, then again every `UploadBacklog.reminderInterval` while it lasts.
    struct UploadAlert: Identifiable, Equatable {
        let id = UUID()
        let pendingSince: Date
        let isQuotaExceeded: Bool
    }

    struct Problem: Equatable {
        let message: String
        let detail: String?
    }

    enum Summary: Equatable {
        case off
        case waiting
        case syncing
        case upToDate
        case problem(Problem)
    }

    /// The person wants sync. It can still be paused for this launch, see `isMirroring`.
    let isEnabled: Bool
    /// Whether the store is mirrored to CloudKit this launch. Off while iCloud reports no usable account, or a
    /// different account from the last launch.
    private(set) var isMirroring: Bool

    @Published private(set) var lastSynced: Date?
    @Published private var accountStatus: CKAccountStatus?
    @Published private var problems: [NSPersistentCloudKitContainer.EventType: Problem] = [:]
    @Published private var eventsInProgress: [UUID: NSPersistentCloudKitContainer.EventType] = [:]
    /// Whether the last import that finished failed, so the window's status doesn't say "Up to date" after it.
    private(set) var lastImportFailed = false

    private var hasSetUpThisLaunch = false
    private var hasImportedThisLaunch = false
    /// Goes up whenever setup or an import starts or ends, or the account changes, so a restore can tell that the
    /// store may have changed under it. Main thread.
    private(set) var incomingGeneration = 0
    private var importState: RestoreReadiness.ImportState
    /// An import that began before this was for the account that's gone. Main thread.
    private var importsForgottenAt = Date.distantPast
    private static let importStateKey = DataController.ownKeyPrefix + "integrity.importState"

    /// Whether CloudKit is importing changes from iCloud right now: what the window's "Syncing" status shows.
    var isImporting: AnyPublisher<Bool, Never> {
        $eventsInProgress
            .map { $0.values.contains(.import) }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }
    @Published private(set) var uploadBacklog: UploadBacklog
    @Published var uploadAlert: UploadAlert?

    private static let lastSyncedKey = "lastICloudSync"
    private static let uploadBacklogKey = "integrity.uploadBacklog"
    /// At launch the backlog is what earlier launches left. CloudKit usually exports it within seconds, so the
    /// person isn't told until an upload has been tried this launch, or this long has passed.
    static let launchGrace: TimeInterval = 120
    private let launchDate = Date.now
    private var uploadsAttemptedThisLaunch = false
    /// Serial, so the last sync date written is the newest one.
    private static let defaultsQueue = DispatchQueue(label: "com.rafaelsoh.dime.syncStatusDefaults", qos: .utility)
    private let containerIdentifier: String
    private var observers: [NSObjectProtocol] = []

    init(isEnabled: Bool, isMirroring: Bool, containerIdentifier: String) {
        self.isEnabled = isEnabled
        self.isMirroring = isMirroring
        self.containerIdentifier = containerIdentifier
        let defaults = UserDefaults(suiteName: "group.com.rafaelsoh.dime")
        let lastSynced = defaults?.object(forKey: Self.lastSyncedKey) as? Date
        self.lastSynced = lastSynced
        importState = .atLaunch(stored: defaults?.string(forKey: Self.importStateKey), lastSynced: lastSynced)
        uploadBacklog = defaults?.data(forKey: Self.uploadBacklogKey).flatMap { try? JSONDecoder().decode(UploadBacklog.self, from: $0) } ?? UploadBacklog()

        guard isEnabled else {
            // With sync off, nothing is expected to reach iCloud.
            if uploadBacklog != UploadBacklog() {
                uploadBacklog = UploadBacklog()
                defaults?.removeObject(forKey: Self.uploadBacklogKey)
            }
            return
        }

        observers.append(NotificationCenter.default.addObserver(forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil, queue: .main) { [weak self] notification in
            guard let event = notification.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey] as? NSPersistentCloudKitContainer.Event else {
                return
            }

            self?.handle(event)
        })

        observers.append(NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
            DataIntegrityLog.breadcrumb("iCloud account changed")
            self?.forgetImports()
            self?.refreshAccountStatus()
        })

        refreshAccountStatus()

        if isMirroring {
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.launchGrace) { [weak self] in
                self?.evaluateUploadBacklog()
            }
        }
    }

    var summary: Summary {
        guard isEnabled else {
            return .off
        }

        if let accountProblem {
            return .problem(accountProblem)
        }

        // The account became usable after launch, or changed; mirroring starts the next time Dime opens.
        guard isMirroring else {
            return pauseProblem.map(Summary.problem) ?? .waiting
        }

        // Export failures come first: they mean changes made on this device exist nowhere else.
        if let problem = problems[.export] ?? problems[.import] ?? problems[.setup] {
            return .problem(problem)
        }

        // Carried over from earlier launches: changes that still haven't reached iCloud.
        if let uploadProblem {
            return .problem(uploadProblem)
        }

        if eventsInProgress.values.contains(where: { $0 != .setup }) {
            return .syncing
        }

        // Setup can stall indefinitely, for example while the iCloud account is being checked.
        if eventsInProgress.values.contains(.setup) || lastSynced == nil {
            return .waiting
        }

        return .upToDate
    }

    /// What stops iCloud from bringing entries in, when something does.
    var incomingProblem: Problem? {
        accountProblem ?? pauseProblem ?? problems[.setup] ?? problems[.import]
    }

    func restoreReadiness(isGateOpen: Bool) -> RestoreReadiness {
        RestoreReadiness(
            isSyncEnabled: isEnabled,
            isMirroring: isMirroring,
            hasNoAccount: accountStatus == .noAccount || accountStatus == .restricted,
            importState: importState,
            hasIncomingProblem: incomingProblem != nil,
            isReceiving: eventsInProgress.values.contains { $0 != .export },
            hasImportedThisLaunch: hasImportedThisLaunch,
            hasSetUpThisLaunch: hasSetUpThisLaunch,
            isGateOpen: isGateOpen
        )
    }

    /// The account went away or changed. CloudKit may empty the store and fill it again, so only an import from now
    /// on says that everything is here. Main thread.
    func forgetImports() {
        hasImportedThisLaunch = false
        hasSetUpThisLaunch = false
        incomingGeneration += 1
        importsForgottenAt = .now

        if importState == .imported {
            setImportState(.incomplete)
        }
    }

    private func setImportState(_ state: RestoreReadiness.ImportState) {
        guard state != importState else {
            return
        }

        importState = state
        Self.defaultsQueue.async {
            UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.set(state.rawValue, forKey: Self.importStateKey)
        }
    }

    private var uploadProblem: Problem? {
        guard uploadBacklog.needsAttention(now: .now), let since = uploadBacklog.pendingSince else {
            return nil
        }

        if uploadBacklog.isQuotaExceeded {
            return Problem(message: String(localized: "Your iCloud storage is full, so new changes aren't being backed up or synced. Free up space in the Settings app."), detail: nil)
        }

        let date = since.formatted(date: .abbreviated, time: .omitted)
        return Problem(
            message: String(localized: "Changes made since \(date) haven't reached iCloud yet, so they're only on this device. Dime will keep trying."),
            detail: uploadBacklog.lastFailure
        )
    }

    /// Why mirroring was paused at launch, when Settings should say more than "waiting".
    private var pauseProblem: Problem?

    /// The store was opened without iCloud for this launch after all. Main thread.
    func pauseMirroring(because problem: Problem? = nil) {
        guard isMirroring else {
            return
        }

        isMirroring = false
        pauseProblem = problem
        objectWillChange.send()
    }

    // MARK: Upload backlog

    /// A change saved on this device, which the next export should take to iCloud. Any thread.
    func noteLocalChange(at date: Date = .now) {
        guard isMirroring else {
            return
        }

        guard Thread.isMainThread else {
            DispatchQueue.main.async {
                self.noteLocalChange(at: date)
            }
            return
        }

        updateUploadBacklog { $0.changeSaved(at: date) }
    }

    /// The person has seen the alert. It comes back after `UploadBacklog.reminderInterval` if nothing changes.
    func acknowledgeUploadAlert() {
        uploadAlert = nil
        updateUploadBacklog { $0.lastAlerted = .now }
    }

    /// Reports a stall to Sentry once per app version, and raises the alert when one is due. Main thread.
    func evaluateUploadBacklog(now: Date = .now) {
        // Without a usable account, Settings already asks the person to sign in, and nothing is mirrored.
        guard isMirroring, accountProblem == nil, uploadBacklog.needsAttention(now: now), let since = uploadBacklog.pendingSince else {
            return
        }

        guard uploadsAttemptedThisLaunch || now.timeIntervalSince(launchDate) >= Self.launchGrace else {
            return
        }

        let reason = uploadBacklog.isQuotaExceeded ? "quota" : (uploadBacklog.lastFailure == nil ? "silent" : "failing")
        var tokens = ["reason": reason]
        if let failure = uploadBacklog.lastFailure {
            tokens["failure"] = failure
        }

        DataIntegrityLog.captureOnce(
            key: "upload-stalled.\(reason)",
            message: "iCloud uploads stalled",
            numbers: ["hoursPending": Int(now.timeIntervalSince(since) / 3600)],
            flags: ["quotaExceeded": uploadBacklog.isQuotaExceeded],
            tokens: tokens
        )

        if uploadAlert == nil, uploadBacklog.shouldAlert(now: now) {
            uploadAlert = UploadAlert(pendingSince: since, isQuotaExceeded: uploadBacklog.isQuotaExceeded)
        }
    }

    private func updateUploadBacklog(_ change: (inout UploadBacklog) -> Void) {
        var backlog = uploadBacklog
        change(&backlog)

        guard backlog != uploadBacklog else {
            return
        }

        uploadBacklog = backlog
        let data = try? JSONEncoder().encode(backlog)

        // App-group writes wait on the preferences daemon (DIME-IOS-1P), and this runs after every save.
        Self.defaultsQueue.async {
            UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.set(data, forKey: Self.uploadBacklogKey)
        }
    }

    private var accountProblem: Problem? {
        guard let accountStatus else {
            return nil
        }

        switch accountStatus {
        case .available:
            return nil
        case .noAccount:
            return Problem(message: String(localized: "Sign in to iCloud in the Settings app to back up and sync your data."), detail: nil)
        case .restricted:
            return Problem(message: String(localized: "iCloud is restricted on this device, so your data isn't being backed up."), detail: nil)
        case .temporarilyUnavailable:
            return Problem(message: String(localized: "iCloud is temporarily unavailable. Check your Apple Account in the Settings app."), detail: nil)
        case .couldNotDetermine:
            return Problem(message: String(localized: "Couldn't check your iCloud account."), detail: nil)
        @unknown default:
            return Problem(message: String(localized: "Couldn't check your iCloud account."), detail: nil)
        }
    }

    private func handle(_ event: NSPersistentCloudKitContainer.Event) {
        if event.type != .export {
            incomingGeneration += 1
        }

        guard let endDate = event.endDate else {
            eventsInProgress[event.identifier] = event.type
            return
        }

        if event.type == .import {
            lastImportFailed = !event.succeeded
        }

        // Last, so whoever watches progress already sees how the import ended.
        defer { eventsInProgress[event.identifier] = nil }

        if event.succeeded {
            problems[event.type] = nil

            if event.type == .setup {
                hasSetUpThisLaunch = true

                // From here on iCloud may hold entries this store doesn't. Not when setup fails, as it does for
                // someone who has never signed in.
                if importState == .never {
                    setImportState(.incomplete)
                }
            } else if event.type == .import, event.startDate > importsForgottenAt {
                hasImportedThisLaunch = true
                setImportState(.imported)
            }

            if event.type != .setup {
                lastSynced = endDate
                // An app-group write waits on the preferences daemon, and on the main thread that wait ended
                // the app (DIME-IOS-1P). Exports follow every save, so this runs often.
                Self.defaultsQueue.async {
                    UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.set(endDate, forKey: Self.lastSyncedKey)
                }
            }
        } else if let error = event.error {
            problems[event.type] = Self.problem(for: error)
        }

        trackUploads(after: event, endedAt: endDate)
    }

    private func trackUploads(after event: NSPersistentCloudKitContainer.Event, endedAt endDate: Date) {
        if event.type == .export, event.succeeded {
            uploadsAttemptedThisLaunch = true
            updateUploadBacklog { $0.exportSucceeded(startedAt: event.startDate) }
        } else if let error = event.error {
            let quotaExceeded = Self.cloudKitErrorCodes(in: error).contains(.quotaExceeded)

            // A full iCloud can fail setup before any export runs; other setup and import failures say nothing about uploads.
            guard event.type == .export || quotaExceeded else {
                return
            }

            uploadsAttemptedThisLaunch = true
            let summary = DataIntegrityLog.failureSummary(for: error)
            updateUploadBacklog {
                $0.exportFailed(at: endDate, failure: "\(summary.domain):\(summary.code)", quotaExceeded: quotaExceeded, network: Self.isNetworkError(error))
            }
        }

        evaluateUploadBacklog()
    }

    private func refreshAccountStatus() {
        CKContainer(identifier: containerIdentifier).accountStatus { [weak self] status, error in
            // Read at the next launch to decide whether to mirror. An error leaves the last answer in place.
            if error == nil {
                UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.set(status.rawValue, forKey: DataController.lastICloudAccountStatusKey)
            }

            DispatchQueue.main.async {
                self?.accountStatus = status

                // An error, such as being offline, says nothing about the account.
                if error == nil, status == .noAccount || status == .restricted {
                    self?.forgetImports()
                }
            }
        }
    }

    static func problem(for error: Error) -> Problem {
        for code in cloudKitErrorCodes(in: error) {
            switch code {
            case .quotaExceeded:
                return Problem(message: String(localized: "Your iCloud storage is full, so new changes aren't being backed up or synced. Free up space in the Settings app."), detail: nil)
            case .notAuthenticated:
                return Problem(message: String(localized: "Sign in to iCloud in the Settings app to back up and sync your data."), detail: nil)
            case .accountTemporarilyUnavailable:
                return Problem(message: String(localized: "iCloud is temporarily unavailable. Check your Apple Account in the Settings app."), detail: nil)
            case .networkUnavailable, .networkFailure:
                return Problem(message: String(localized: "You're offline. Changes will sync when you're back online."), detail: nil)
            case .userDeletedZone:
                return Problem(message: String(localized: "Dime's data was deleted from iCloud in the Settings app."), detail: nil)
            case .serviceUnavailable, .requestRateLimited, .zoneBusy:
                return Problem(message: String(localized: "iCloud is busy right now. Dime will try again automatically."), detail: nil)
            default:
                continue
            }
        }

        let nsError = error as NSError
        return Problem(message: String(localized: "Sync ran into a problem and will try again."), detail: "\(nsError.domain) \(nsError.code)")
    }

    static func isNetworkError(_ error: Error) -> Bool {
        cloudKitErrorCodes(in: error).contains { $0 == .networkUnavailable || $0 == .networkFailure }
    }

    /// CloudKit codes that are not Dime's to fix: a full iCloud, which "iCloud uploads stalled" already reports
    /// with `reason` quota, and a busy or rate-limited server, which CloudKit retries by itself.
    private static let waitingCloudKitErrorCodes: Set<CKError.Code> = [
        .quotaExceeded, .serviceUnavailable, .requestRateLimited, .zoneBusy, .networkUnavailable, .networkFailure
    ]

    /// Every CloudKit code in the error, partial failures included, is one of `waitingCloudKitErrorCodes`.
    /// A partial failure (CKError 2) with no per-record codes says nothing, so it doesn't count.
    static func isWaitingOnICloud(_ error: Error) -> Bool {
        let codes = cloudKitErrorCodes(in: error).filter { $0 != .partialFailure }
        return !codes.isEmpty && codes.allSatisfy(waitingCloudKitErrorCodes.contains)
    }

    // NSPersistentCloudKitContainer wraps CloudKit errors in its own errors and in per-record partial failures.
    private static func cloudKitErrorCodes(in error: Error) -> [CKError.Code] {
        var codes: [CKError.Code] = []
        var pending: [Error] = [error]

        while let next = pending.popLast() {
            if let cloudKitError = next as? CKError {
                codes.append(cloudKitError.code)

                if let partialErrors = cloudKitError.partialErrorsByItemID {
                    pending.append(contentsOf: partialErrors.values)
                }
            }

            if let underlying = (next as NSError).userInfo[NSUnderlyingErrorKey] as? Error {
                pending.append(underlying)
            }
        }

        return codes
    }
}

// Recurring transactions may only be generated from data that is current with iCloud. Otherwise a device
// that was offline or in the background logs occurrences that another device has already logged.
struct RecurringGenerationGate {
    private(set) var isOpen: Bool
    private let isSyncEnabled: Bool
    private var isAccountUnavailable = false
    private var isOnline = true

    init(isSyncEnabled: Bool) {
        self.isSyncEnabled = isSyncEnabled
        isOpen = !isSyncEnabled
    }

    mutating func syncEventFinished(isImport: Bool, succeeded: Bool, isNetworkError: Bool) {
        if succeeded {
            if isImport {
                isOpen = true
            }
        } else if isNetworkError {
            needsFreshImport()
        } else {
            // Sync is failing for some other reason; waiting would stop recurring transactions indefinitely.
            isOpen = true
        }
    }

    mutating func accountBecameUnavailable() {
        isAccountUnavailable = true
        isOpen = true
    }

    mutating func needsFreshImport() {
        guard isSyncEnabled, !isAccountUnavailable else {
            return
        }

        isOpen = false
    }

    @discardableResult
    mutating func connectivityChanged(isOnline: Bool) -> Bool {
        guard isOnline != self.isOnline else {
            return false
        }

        self.isOnline = isOnline
        needsFreshImport()
        return true
    }

    // Offline, local data can't be checked against what other devices logged, so keep waiting.
    mutating func fallbackElapsed() {
        if isOnline {
            isOpen = true
        }
    }
}

class DataController: ObservableObject {
    static let shared = DataController()

    static let iCloudSyncEnabledKey = "iCloudSyncEnabled"
    /// Before the names of what this app alone keeps track of. The Mac app and the iPad version share the app group's
    /// preferences but not their backups, so each needs its own.
    #if os(macOS)
    static let ownKeyPrefix = "mac."
    #else
    static let ownKeyPrefix = ""
    #endif
    static let lastBulkDeletionKey = ownKeyPrefix + "lastBulkDeletion"
    static let didEraseAllDataKey = "didEraseAllData"
    static let dataIsCurrentNotification = Notification.Name("DimeDataIsCurrentWithICloud")
    /// Records written by a widget or intent were merged into the app. Saves in this process post NSManagedObjectContextDidSave.
    static let extensionWritesMergedNotification = Notification.Name("DimeExtensionWritesMerged")
    /// A CloudKit import or setup removed at least half the transactions, and not by a bulk delete made here.
    static let transactionsDroppedNotification = Notification.Name("DimeTransactionsDropped")
    static let lastICloudAccountStatusKey = "lastICloudAccountStatus"
    /// Transactions the person deleted on this device since the newest backup was written.
    static let deletedSinceBackupKey = ownKeyPrefix + "integrity.transactionsDeletedSinceBackup"
    /// Transactions the person deleted on this device since the newest pre-migration copy was made. Reset when a
    /// copy is made, not when it's read into a backup: reading can wait for a later launch (the iPhone was locked,
    /// or the read failed), and deletes made in between were zeroed and read as missing (DIME-IOS-6A on 3.2.2).
    static let deletedSinceCopyKey = ownKeyPrefix + "integrity.transactionsDeletedSinceCopy"
    private static let transactionsAtLastLoadKey = "integrity.transactionsAtLastLoad"
    private static let deletedSinceLastLoadKey = "integrity.transactionsDeletedSinceLastLoad"
    /// Erase All was used since the store was last loaded. `didEraseAllDataKey` stays set for good, so it can't say when.
    private static let erasedSinceLastLoadKey = "integrity.erasedAllSinceLastLoad"

    /// iCloud said there's no account, or a restricted one, the last time it was asked.
    static var lastKnownICloudAccountIsUnavailable: Bool {
        guard let raw = UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.object(forKey: lastICloudAccountStatusKey) as? Int,
              let status = CKAccountStatus(rawValue: raw)
        else {
            return false
        }

        return status == .noAccount || status == .restricted
    }
    private static let cloudKitContainerIdentifier = "iCloud.com.rafaelsoh.dime"

    static var isICloudSyncPreferred: Bool {
        UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.object(forKey: iCloudSyncEnabledKey) as? Bool ?? true
    }

    // 2.1.3 kept this setting in iCloud key-value storage and honoured it. Carry the user's choice over once.
    private static func migrateLegacyICloudSyncSetting() {
        #if os(macOS)
        // That choice was made on an iPhone in 2.1.3, before Dime had a Mac app. The key syncs through iCloud, so a
        // new Mac would otherwise inherit an old "off" and never sync. Sync on the Mac is chosen in its own Settings.
        return
        #else
        guard let defaults = UserDefaults(suiteName: "group.com.rafaelsoh.dime"),
              defaults.object(forKey: iCloudSyncEnabledKey) == nil,
              let legacyValue = NSUbiquitousKeyValueStore.default.object(forKey: "icloud_sync") as? Bool
        else {
            return
        }

        defaults.set(legacyValue, forKey: iCloudSyncEnabledKey)
        DataIntegrityLog.breadcrumb(
            "legacy iCloud sync setting carried over",
            flags: ["enabled": legacyValue]
        )
        #endif
    }

    var container = NSPersistentCloudKitContainer(name: "MainModel")

    /// Whether the store is mirrored to CloudKit this launch. Turned off before the store opens when iCloud has no
    /// usable account, or a different one from the last launch.
    private(set) var isCloudKitSyncEnabled: Bool
    let syncStatus: CloudSyncStatus

    /// What opening the store is doing, for the status at the top of the window. Main thread.
    enum StoreActivity: Equatable {
        /// Opening the store. Nothing can be shown until it's open.
        case opening
        /// Migrating the store to this version's model after an update.
        case updating
        case ready
    }

    /// The app opens the store on a background queue, so the window can say what's happening and a long
    /// migration can't be ended by the launch watchdog. Extensions and tests open it before init returns.
    @Published private(set) var storeActivity: StoreActivity = .ready
    /// Waiting for iCloud to bring this device up to date, after launch and after returning to the foreground.
    @Published private(set) var isWaitingForICloud = false
    /// The network, as last seen while mirroring. Always true when nothing is mirrored.
    @Published private(set) var isOnline = true
    /// When a CloudKit setup, import or export last failed for a reason other than the network.
    @Published private(set) var lastSyncFailure: Date?
    /// Why iCloud sync was paused for this launch although the person wants it, shown once as an alert.
    @Published var syncPausedNotice: SyncPausedNotice?
    /// The newest unexplained drop in transactions this launch. Backups offer a restore when they can, and the
    /// person is told when nothing on this device can bring the entries back.
    @Published private(set) var detectedLoss: DetectedLoss?

    struct SyncPausedNotice: Identifiable, Equatable {
        enum Reason: String {
            /// iCloud reports no account, or a restricted one.
            case noAccount
            /// Signed in to a different iCloud account from the last launch.
            case accountChanged
        }

        let reason: Reason
        var id: String { reason.rawValue }
    }

    struct DetectedLoss: Identifiable, Equatable {
        let id = UUID()
        /// Transactions before the drop.
        let before: Int
        /// Transactions after it.
        let after: Int
        /// A short token for Sentry and the support email: migration, emptied, cloudKit or local.
        let source: String
    }

    /// The iCloud account (hashed) seen at the previous launch that mirrored, so a change of account is caught
    /// before CloudKit removes the records it mirrored for the old one.
    static let iCloudIdentityKey = "integrity.iCloudIdentity"
    private static let noAccountNoticeShownKey = "integrity.noAccountNoticeShown"
    /// The current account's hash, waiting for the person to choose to sync with it.
    private var pendingICloudIdentity: String?
    /// Run once the store has finished opening, loaded or not. Main thread.
    private var storeOpenWaiters: [() -> Void] = []

    /// Why the store couldn't be opened, shown instead of the app until a retry succeeds. Nil once it's loaded.
    @Published private(set) var storeLoadFailure: StoreLoadFailure?

    struct StoreLoadFailure: Equatable {
        let domain: String
        let code: Int
        var isOutOfSpace = false
    }

    /// A save that failed, shown once until a save succeeds or the app comes back to the foreground. The
    /// changes stay in the view context and are saved again then; telling people matters because they're
    /// lost if the app is closed first.
    @Published private(set) var saveFailure: SaveFailure?

    struct SaveFailure: Identifiable, Equatable {
        let id = UUID()
        let isOutOfSpace: Bool
    }

    private var isSaveFailureAcknowledged = false
    /// Domain and code of save failures already sent this launch; a full disk fails every save after it.
    private var reportedSaveFailures: Set<String> = []

    var isStoreLoaded: Bool {
        !container.persistentStoreCoordinator.persistentStores.isEmpty
    }

    private var isAppExtension = false
    private var reportsIntegrity = false
    private var migrationNeededAtLaunch = false
    private var countsBeforeMigration: [String: Int]?

    private let logger = Logger(subsystem: "com.rafaelsoh.dime", category: "DataController")

    /// New transactions without a category wait here for Apple Intelligence to pick one.
    var autoCategoryQueue = AutoCategoryQueue()

    // Main thread only.
    private var recurringGate: RecurringGenerationGate {
        didSet {
            let waiting = !recurringGate.isOpen
            if waiting != isWaitingForICloud {
                isWaitingForICloud = waiting
            }
        }
    }
    private var transactionCountAtCloudKitEventStart: [UUID: Int] = [:]
    private var cloudKitEventsInProgress: Set<UUID> = []
    private var recurringFallback: DispatchWorkItem?
    private var pathMonitor: NWPathMonitor?

    init() {
        #if DEBUG
        // Unit tests run inside the app, and must never open the simulator's real store.
        let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        let demoDataset = DemoDataset(arguments: ProcessInfo.processInfo.arguments) ?? (isRunningTests ? .minimal : nil)
        let usesDemoData = demoDataset != nil
        #else
        let usesDemoData = false
        #endif

        // The widget and intents extensions open this same file through the app group. CloudKit mirroring
        // does not support several processes syncing one store, so only the app mirrors it and exports
        // whatever the extensions write from persistent history.
        let isAppExtension = Bundle.main.bundleURL.pathExtension == "appex"
        self.isAppExtension = isAppExtension

        let description = NSPersistentStoreDescription()

        // Only the app migrates the store. After an update the widget is often started at the same moment as
        // the app, and two processes migrating one file make one of them fail (NSMigrationError 134110). A
        // widget can also be stopped by its memory limit partway through. Until the app has migrated the
        // file, an extension simply doesn't open it.
        description.shouldMigrateStoreAutomatically = !isAppExtension
        description.shouldInferMappingModelAutomatically = !isAppExtension
        description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        description.setOption(true as NSNumber, forKey: NSPersistentStoreRemoteChangeNotificationPostOptionKey)

        if !isAppExtension {
            Self.migrateLegacyICloudSyncSetting()
        }

        // With no iCloud account (or a restricted one), mirroring fails its setup (NSCocoaErrorDomain 134405), and
        // right after that the store read as empty (DIME-IOS-E); CloudKit also clears a mirrored store's records
        // when the account goes away. So while iCloud last reported no usable account, the store opens on its own.
        // The preference is untouched, and the next launch after an account appears mirrors again.
        let syncPreferred = !isAppExtension && !usesDemoData && Self.isICloudSyncPreferred
        let accountUnavailable = syncPreferred && Self.lastKnownICloudAccountIsUnavailable
        isCloudKitSyncEnabled = syncPreferred && !accountUnavailable
        syncStatus = CloudSyncStatus(isEnabled: syncPreferred, isMirroring: isCloudKitSyncEnabled, containerIdentifier: Self.cloudKitContainerIdentifier)
        recurringGate = RecurringGenerationGate(isSyncEnabled: isCloudKitSyncEnabled)

        if accountUnavailable {
            DataIntegrityLog.breadcrumb("iCloud sync paused: no iCloud account at the last check", persist: true)
        }

        if isCloudKitSyncEnabled {
            description.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: Self.cloudKitContainerIdentifier)
        } else {
            description.cloudKitContainerOptions = nil
        }

        let groupID = "group.com.rafaelsoh.dime"

        if usesDemoData {
            // An in-memory SQLite store, so demo data never touches the user's real store.
            description.url = URL(fileURLWithPath: "/dev/null")
        } else if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID) {
            description.url = url.appendingPathComponent("Main.sqlite")
        }

        container.persistentStoreDescriptions = [description]

        let storeURL = description.url
        let migrationNeeded = !usesDemoData && !isAppExtension && storeURL.map {
            StoreSnapshot.needsMigration(storeAt: $0, to: container.managedObjectModel)
        } ?? false

        reportsIntegrity = !usesDemoData
        migrationNeededAtLaunch = migrationNeeded
        isWaitingForICloud = !recurringGate.isOpen

        container.viewContext.automaticallyMergesChangesFromParent = true
        // CloudKit imports and other processes write to the same rows this context holds. With the default
        // NSErrorMergePolicy the first overlapping change makes this and every later save fail.
        container.viewContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy

        if !isAppExtension && !usesDemoData {
            // The app shows the window, with what's happening, while the store opens. Opening on the main thread
            // left people on the launch screen through a migration, which the watchdog could end, and gave no
            // time to ask iCloud about the account before CloudKit was attached to the store.
            storeActivity = migrationNeeded ? .updating : .opening
            openStoreInBackground(storeURL: storeURL, migrationNeeded: migrationNeeded)
        } else {
            if migrationNeeded, let storeURL {
                // The earlier model versions and their coordinators are released before any view runs.
                countsBeforeMigration = autoreleasepool {
                    prepareForMigration(storeAt: storeURL)
                }
            }

            if let error = loadStoreRetrying(after: [1]) {
                storeFailedToLoad(error)
            }
        }

        observeExtensionWrites(isAppExtension: isAppExtension)

        if !isAppExtension && !usesDemoData {
            observeMainAccountName()
        }

        if isCloudKitSyncEnabled {
            observeCloudKitSync()
        }

        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-initializeCloudKitSchema") {
            initializeCloudKitSchema()
        }

        if let demoDataset {
            seedDemoData(demoDataset)
        }
        #endif
    }

    // MARK: Loading the store

    /// Counts the records and keeps a copy of the file before Core Data migrates it. Returns the counts.
    private func prepareForMigration(storeAt storeURL: URL) -> [String: Int]? {
        var countsBeforeMigration: [String: Int]?
        // Loaded once for both uses. They claim no app classes either way (see StoreSnapshot.modelVersions).
        let versions = StoreSnapshot.modelVersions()
        let sourceModel = StoreSnapshot.sourceModel(forStoreAt: storeURL, among: versions)

        if let sourceModel {
            countsBeforeMigration = StoreSnapshot.recordCounts(storeAt: storeURL, model: sourceModel)
        }

        var startingNumbers = countsBeforeMigration ?? [:]
        let facts = Self.storeFileFacts(storeURL)
        startingNumbers["fileBytes"] = facts.bytes
        startingNumbers["walBytes"] = facts.walBytes
        DataIntegrityLog.breadcrumb(
            "migration starting",
            numbers: startingNumbers,
            flags: [
                "sourceModelFound": sourceModel != nil,
                "counted": countsBeforeMigration != nil,
                "cloudKit": isCloudKitSyncEnabled
            ],
            persist: true
        )

        do {
            let snapshotDirectory = StoreSnapshot.directory(forStoreAt: storeURL)
            let copiedBySQLite: (Error) -> Void = { error in
                if case StoreSnapshot.SnapshotError.unknownSourceModel = error {
                    DataIntegrityLog.breadcrumb(
                        "pre-migration snapshot made by SQLite for an unknown model",
                        flags: ["cloudKit": self.isCloudKitSyncEnabled],
                        persist: true
                    )
                    return
                }

                let nsError = error as NSError
                DataIntegrityLog.breadcrumb(
                    "pre-migration snapshot made by SQLite after Core Data refused",
                    numbers: ["coreDataCode": nsError.code],
                    flags: ["cloudKit": self.isCloudKitSyncEnabled],
                    persist: true
                )
            }

            if let snapshot = try StoreSnapshot.snapshotIfMigrationNeeded(storeAt: storeURL, to: container.managedObjectModel, sourceModels: versions, in: snapshotDirectory, copiedBySQLite: copiedBySQLite) {
                logger.notice("Saved the store before migrating it")
                // The copy holds everything deleted before now, so only later deletes count against it.
                UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.set(0, forKey: Self.deletedSinceCopyKey)
                let bytes = (try? snapshot.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                DataIntegrityLog.breadcrumb(
                    "pre-migration snapshot saved",
                    numbers: ["bytes": bytes],
                    flags: ["cloudKit": isCloudKitSyncEnabled],
                    persist: true
                )
            }
        } catch StoreSnapshot.SnapshotError.notEnoughSpace {
            logger.notice("Not saving the store before migrating it: too little free space")
            DataIntegrityLog.breadcrumb(
                "pre-migration snapshot skipped for lack of space",
                numbers: countsBeforeMigration ?? [:],
                flags: ["cloudKit": isCloudKitSyncEnabled],
                persist: true
            )
        } catch {
            let nsError = error as NSError
            logger.error("Saving the store before migrating it failed: \(nsError.domain, privacy: .public) \(nsError.code, privacy: .public)")
            DataIntegrityLog.capture(
                error,
                message: "Pre-migration snapshot failed",
                numbers: countsBeforeMigration ?? [:],
                flags: ["cloudKit": isCloudKitSyncEnabled, "outOfSpace": DataIntegrityLog.isOutOfSpace(error)]
            )
        }

        return countsBeforeMigration
    }

    /// Adds the store to the coordinator. Returns the error when it can't be opened; never crashes, because
    /// a crash on launch leaves people with no way to their data short of deleting the app.
    private func loadStore() -> NSError? {
        var loadError: NSError?
        let migrationNeeded = migrationNeededAtLaunch
        let countsBefore = self.countsBeforeMigration

        // With the default shouldAddStoreAsynchronously, the completion runs before this returns.
        container.loadPersistentStores { description, error in
            if let error = error as NSError? {
                loadError = error
                return
            }

            guard self.reportsIntegrity else {
                return
            }

            // The completion is not guaranteed to be on the view context's queue.
            let loadedURL = description.url
            DispatchQueue.main.async {
                self.noteStoreLoaded(
                    storeURL: loadedURL,
                    migrationNeeded: migrationNeeded,
                    countsBeforeMigration: countsBefore
                )

                if migrationNeeded {
                    // Extensions don't open a store that still needs migrating, so widgets show nothing until now.
                    WidgetReloader.reloadAll()
                }
            }
        }

        return loadError
    }

    /// Loads the store, and in the app tries again after each of `delays` while it fails. Returns the error when
    /// it still can't.
    private func loadStoreRetrying(after delays: [TimeInterval]) -> NSError? {
        guard let firstError = loadStore() else {
            return nil
        }

        guard !isAppExtension else {
            return firstError
        }

        var lastError = firstError

        // Another process holding the file, or finishing what it was doing with it, usually lets go within moments
        // (DIME-IOS-2S: 256 at launch, open on the retry a second later on one iPhone, three failed taps of Try
        // Again on another). Off the main thread these attempts cost nothing but the wait.
        for (index, delay) in delays.enumerated() {
            // A full device stays full until the person frees space.
            guard !DataIntegrityLog.isOutOfSpace(lastError) else {
                break
            }

            Thread.sleep(forTimeInterval: delay)

            guard let error = loadStore() else {
                DataIntegrityLog.capture(
                    firstError,
                    message: "Persistent store loaded on the second attempt",
                    numbers: ["attempt": index + 2],
                    flags: ["migrationNeeded": migrationNeededAtLaunch, "cloudKit": isCloudKitSyncEnabled]
                )
                return nil
            }

            lastError = error
        }

        return lastError
    }

    /// Asks iCloud about the account, then migrates and loads the store, off the main thread. The window shows
    /// `storeActivity` meanwhile, and nothing reads the store until `finishOpeningStore` marks it ready.
    private func openStoreInBackground(storeURL: URL?, migrationNeeded: Bool) {
        let startedAt = Date()
        let startedAtUptime = ProcessInfo.processInfo.systemUptime
        let wantsMirroring = isCloudKitSyncEnabled

        DataIntegrityLog.breadcrumb("opening the store", flags: ["migrationNeeded": migrationNeeded, "cloudKit": wantsMirroring])

        DispatchQueue.global(qos: .userInitiated).async { [self] in
            // Decided before CloudKit is attached: at setup it removes the records it mirrored when it finds no
            // account or a different one, and the first launch after an update had no earlier answer to go on.
            if wantsMirroring, let pause = mirroringPauseBeforeOpening() {
                container.persistentStoreDescriptions.first?.cloudKitContainerOptions = nil

                // Queued before the store loads, so the load's own report already says nothing is mirrored.
                DispatchQueue.main.async {
                    self.applyMirroringPause(pause)
                }
            }

            if migrationNeeded, let storeURL {
                // Read by loadStore below, then on the main thread once it's done.
                countsBeforeMigration = autoreleasepool {
                    prepareForMigration(storeAt: storeURL)
                }
            }

            let error = loadStoreRetrying(after: [0.5, 1, 2, 4])

            DispatchQueue.main.async {
                self.finishOpeningStore(error: error, startedAt: startedAt, startedAtUptime: startedAtUptime)
            }
        }
    }

    /// Main thread. The store is open, or it failed to open and `storeLoadFailure` says why.
    private func finishOpeningStore(error: NSError?, startedAt: Date, startedAtUptime: TimeInterval) {
        let milliseconds = Int(Date().timeIntervalSince(startedAt) * 1000)
        // Every report of DIME-IOS-6H spent most of its minutes or hours with the app in the background or
        // paused, or the phone asleep, which system uptime doesn't count. Nobody was waiting on that open.
        let asleep = Date().timeIntervalSince(startedAt) - (ProcessInfo.processInfo.systemUptime - startedAtUptime) > 2
        let interrupted = asleep || MainThreadActivity.wasInterrupted(since: startedAtUptime)

        if let error {
            storeFailedToLoad(error)
        } else {
            extensionHistoryToken = container.persistentStoreCoordinator.currentPersistentHistoryToken(fromStores: nil)
        }

        let slow = milliseconds >= 10000
        let flags = ["loaded": error == nil, "migrationNeeded": migrationNeededAtLaunch, "cloudKit": isCloudKitSyncEnabled, "interrupted": interrupted]
        DataIntegrityLog.breadcrumb("store opened", numbers: ["ms": milliseconds], flags: flags, persist: slow)

        if slow && !interrupted {
            // Long enough that people close the app, or delete it, believing their data is gone.
            DataIntegrityLog.captureOnce(
                key: "slow-store-open",
                message: "Opening the store took over 10 seconds",
                numbers: ["ms": milliseconds],
                flags: flags
            )
        }

        storeActivity = .ready

        let waiters = storeOpenWaiters
        storeOpenWaiters = []
        waiters.forEach { $0() }

        if error == nil {
            if !isCloudKitSyncEnabled {
                // Nothing else watches a store that isn't mirrored; a drop shortly after opening is caught here.
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                    self?.checkForUnexpectedDrop(trigger: "afterOpen")
                }
            }

            updateRecurringTransactionsIfReady()
        }
    }

    /// Runs `action` on the main thread once the store has finished opening, whether or not it loaded. Main thread.
    func whenStoreOpened(_ action: @escaping () -> Void) {
        if storeActivity == .ready {
            action()
        } else {
            storeOpenWaiters.append(action)
        }
    }

    /// Returns once the store has finished opening, loaded or not. At once in extensions, which open it in init.
    func waitForStoreOpen() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async {
                self.whenStoreOpened {
                    continuation.resume()
                }
            }
        }
    }

    // MARK: iCloud account before mirroring

    private struct MirroringPause {
        /// A short token for Sentry: noAccount, restricted, accountChanged, accountUnknown…
        let reason: String
        /// What to tell the person, if anything.
        let notice: SyncPausedNotice.Reason?
        /// The new account's hash, when it changed.
        let identity: String?
    }

    /// Whether this launch should open the store without CloudKit, from iCloud's answer about the account.
    /// Blocks while it asks, for a few seconds at most. Off the main thread only.
    private func mirroringPauseBeforeOpening() -> MirroringPause? {
        let defaults = UserDefaults(suiteName: "group.com.rafaelsoh.dime")
        let account = Self.askICloudAccount(timeout: 3)

        guard let status = account.status else {
            // No answer. Mirroring with an unknown account is how the store read as empty on the first launch after
            // an update (DIME-IOS-E): with no earlier answer either, this launch stays on the device.
            guard defaults?.object(forKey: Self.lastICloudAccountStatusKey) == nil else {
                return nil
            }

            DataIntegrityLog.breadcrumb("iCloud sync paused: iCloud didn't say whether there's an account", persist: true)
            return MirroringPause(reason: "accountUnknown", notice: nil, identity: nil)
        }

        defaults?.set(status.rawValue, forKey: Self.lastICloudAccountStatusKey)

        guard status == .available else {
            let reason = Self.accountStatusToken(status)
            let isSignedOut = status == .noAccount || status == .restricted
            let toldBefore = defaults?.bool(forKey: Self.noAccountNoticeShownKey) ?? false

            if isSignedOut, !toldBefore {
                defaults?.set(true, forKey: Self.noAccountNoticeShownKey)
            }

            DataIntegrityLog.breadcrumb("iCloud sync paused before opening the store", tokens: ["reason": reason], persist: true)
            return MirroringPause(reason: reason, notice: isSignedOut && !toldBefore ? .noAccount : nil, identity: nil)
        }

        // Signed in again since: a later "no account" is worth telling about once more.
        defaults?.removeObject(forKey: Self.noAccountNoticeShownKey)

        guard let identity = account.identity else {
            // Couldn't tell who's signed in in time; mirror as before.
            return nil
        }

        guard let previous = defaults?.string(forKey: Self.iCloudIdentityKey), previous != identity else {
            defaults?.set(identity, forKey: Self.iCloudIdentityKey)
            return nil
        }

        DataIntegrityLog.captureOnce(
            key: "icloud-account-changed",
            message: "iCloud account changed since the last launch; sync paused to keep this device's data",
            flags: ["migrationNeeded": migrationNeededAtLaunch]
        )
        return MirroringPause(reason: "accountChanged", notice: .accountChanged, identity: identity)
    }

    /// Main thread.
    private func applyMirroringPause(_ pause: MirroringPause) {
        isCloudKitSyncEnabled = false
        #if os(macOS)
        let changedMessage = String(localized: "A different iCloud account is signed in, so sync is paused and nothing on this Mac is removed.")
        #else
        let changedMessage = String(localized: "A different iCloud account is signed in, so sync is paused and nothing on this iPhone is removed.")
        #endif
        syncStatus.pauseMirroring(because: pause.notice == .accountChanged
            ? CloudSyncStatus.Problem(message: changedMessage, detail: nil)
            : nil)
        recurringGate.accountBecameUnavailable()
        pendingICloudIdentity = pause.identity

        if let notice = pause.notice {
            syncPausedNotice = SyncPausedNotice(reason: notice)
        }

        DataIntegrityLog.breadcrumb("store opening without iCloud", tokens: ["reason": pause.reason], persist: true)
    }

    /// The person chose to sync with the iCloud account they're signed in to now. Mirroring starts at the next
    /// launch; CloudKit then removes what it had mirrored for the old account, and a backup written now brings it back.
    func useCurrentICloudAccount() {
        guard let identity = pendingICloudIdentity else {
            return
        }

        UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.set(identity, forKey: Self.iCloudIdentityKey)
        pendingICloudIdentity = nil
        syncStatus.forgetImports()
        DataIntegrityLog.breadcrumb("new iCloud account accepted", persist: true)
    }

    /// The account status and a hash of the signed-in user's record name, each nil when iCloud didn't answer
    /// within `timeout`. Off the main thread only.
    private static func askICloudAccount(timeout: TimeInterval) -> (status: CKAccountStatus?, identity: String?) {
        let container = CKContainer(identifier: cloudKitContainerIdentifier)
        let status = LockedValue<CKAccountStatus?>(nil)
        let statusAnswered = DispatchSemaphore(value: 0)

        container.accountStatus { answer, error in
            if error == nil {
                status.set(answer)
            }
            statusAnswered.signal()
        }

        guard statusAnswered.wait(timeout: .now() + timeout) == .success, let answered = status.get() else {
            return (nil, nil)
        }

        guard answered == .available else {
            return (answered, nil)
        }

        let identity = LockedValue<String?>(nil)
        let identityAnswered = DispatchSemaphore(value: 0)

        container.fetchUserRecordID { recordID, _ in
            // Only a hash is kept, and only on this device; it's never sent anywhere.
            identity.set(recordID.map { Self.hashedIdentity($0.recordName) })
            identityAnswered.signal()
        }

        _ = identityAnswered.wait(timeout: .now() + timeout)
        return (answered, identity.get())
    }

    private static func hashedIdentity(_ recordName: String) -> String {
        SHA256.hash(data: Data("dime.\(recordName)".utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    /// Whether files protected until first unlock can be read. Set by the app (UIApplication isn't available to
    /// extensions); nil means unknown. Main thread.
    static var isProtectedDataAvailable: (() -> Bool)?
    /// Domain and code of load failures already sent this launch: Try Again and the automatic retries repeat them.
    private var reportedLoadFailures: Set<String> = []

    /// Tries again after a failed open, when something that can stop one may have changed: the device was unlocked,
    /// or Dime came back to the foreground. Main thread.
    func retryLoadingStoreIfItFailed(trigger: String) {
        guard storeLoadFailure != nil, storeActivity == .ready else {
            return
        }

        DataIntegrityLog.breadcrumb("retrying a store that failed to open", tokens: ["trigger": trigger], persist: true)
        retryLoadingStore()
    }

    private func storeFailedToLoad(_ error: NSError) {
        logger.error("Loading the persistent store failed: \(error.domain, privacy: .public) \(error.code, privacy: .public)")
        storeLoadFailure = StoreLoadFailure(domain: error.domain, code: error.code, isOutOfSpace: DataIntegrityLog.isOutOfSpace(error))

        guard reportsIntegrity else {
            return
        }

        let storeURL = container.persistentStoreDescriptions.first?.url

        // Expected in an extension until the app has migrated the file after an update.
        if isAppExtension, let storeURL, StoreSnapshot.needsMigration(storeAt: storeURL, to: container.managedObjectModel) {
            DataIntegrityLog.breadcrumb(
                "store waiting for the app to migrate it",
                flags: ["migrationNeeded": true]
            )
            return
        }

        var numbers = countsBeforeMigration ?? [:]
        let facts = Self.storeFileFacts(storeURL)
        numbers["fileBytes"] = facts.bytes
        numbers["walBytes"] = facts.walBytes
        numbers["snapshotCount"] = facts.snapshotCount
        var flags = [
            "migrationNeeded": migrationNeededAtLaunch,
            "cloudKit": isCloudKitSyncEnabled,
            "fileExists": facts.exists,
            "outOfSpace": DataIntegrityLog.isOutOfSpace(error)
        ]
        // Before the first unlock after a restart the file can't be read; DIME-IOS-2S didn't say either way.
        if Thread.isMainThread, let isProtectedDataAvailable = Self.isProtectedDataAvailable {
            flags["protectedData"] = isProtectedDataAvailable()
        }

        guard reportedLoadFailures.insert("\(error.domain).\(error.code)").inserted else {
            DataIntegrityLog.breadcrumb("persistent store failed to load again", numbers: ["code": error.code], flags: flags, tokens: ["domain": error.domain])
            return
        }

        DataIntegrityLog.capture(
            error,
            message: "Persistent store failed to load",
            numbers: numbers,
            flags: flags
        )
    }

    /// For Shortcuts actions: tries once more to open the store, and throws if it still can't be opened, so an
    /// action doesn't report a total of zero or a transaction logged when nothing was read or saved.
    @available(iOS 16, *)
    @MainActor
    func requireLoadedStore() async throws {
        // A shortcut can start the app while it's still opening the store in the background.
        await waitForStoreOpen()

        // The coordinator may be busy with an import when a shortcut starts (DIME-IOS-1X).
        let coordinator = container.persistentStoreCoordinator
        let loaded = await withCheckedContinuation { continuation in
            coordinator.perform {
                continuation.resume(returning: !coordinator.persistentStores.isEmpty)
            }
        }
        if loaded {
            return
        }

        retryLoadingStore()

        guard isStoreLoaded else {
            throw CustomError.storeUnavailable
        }
    }

    /// Tries again to open a store that failed to load. Main thread only.
    func retryLoadingStore() {
        // The background open is still running; adding the store a second time would fail.
        guard storeActivity == .ready else {
            return
        }

        guard !isStoreLoaded else {
            storeLoadFailure = nil
            return
        }

        if let error = loadStore() {
            storeFailedToLoad(error)
            return
        }

        DataIntegrityLog.breadcrumb("store loaded after retrying", flags: ["migrationNeeded": migrationNeededAtLaunch], persist: true)
        extensionHistoryToken = container.persistentStoreCoordinator.currentPersistentHistoryToken(fromStores: nil)
        storeLoadFailure = nil
        updateRecurringTransactionsIfReady()
    }

    #if DEBUG
    // Debug builds sync with the CloudKit development environment. New attributes must be pushed there
    // with this, then deployed to production in the CloudKit Dashboard before a release ships them.
    private func initializeCloudKitSchema() {
        guard isCloudKitSyncEnabled else {
            logger.error("Not initializing the CloudKit schema: iCloud sync is off or demo data is in use")
            return
        }

        logger.notice("Initializing the CloudKit schema")

        do {
            try container.initializeCloudKitSchema(options: [])
            logger.notice("Initialized the CloudKit schema")
        } catch {
            logger.error("Initializing the CloudKit schema failed: \(String(describing: error), privacy: .public)")
        }
    }
    #endif

    private func observeCloudKitSync() {
        NotificationCenter.default.addObserver(forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil, queue: .main) { [weak self] notification in
            guard let self,
                  let event = notification.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey] as? NSPersistentCloudKitContainer.Event
            else {
                return
            }

            if event.endDate == nil {
                self.cloudKitEventStarted(event)
            } else {
                self.cloudKitEventFinished(event)
            }
        }

        CKContainer(identifier: Self.cloudKitContainerIdentifier).accountStatus { [weak self] status, error in
            DataIntegrityLog.breadcrumb(
                "iCloud account status",
                flags: ["error": error != nil],
                tokens: ["status": Self.accountStatusToken(status)]
            )

            guard status != .available else {
                return
            }

            DispatchQueue.main.async {
                self?.recurringGate.accountBecameUnavailable()
                self?.updateRecurringTransactionsIfReady()
            }
        }

        let pathMonitor = NWPathMonitor()
        pathMonitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                guard let self else {
                    return
                }

                let online = path.status == .satisfied
                if self.isOnline != online {
                    self.isOnline = online
                }

                guard self.recurringGate.connectivityChanged(isOnline: online) else {
                    return
                }

                self.scheduleRecurringFallback()
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "com.rafaelsoh.dime.network"))
        self.pathMonitor = pathMonitor

        scheduleRecurringFallback()
    }

    // MARK: Main account's name and icon

    /// Main's name and icon sync through iCloud key-value storage, since Main has no object in the store.
    private func observeMainAccountName() {
        // Key-value storage answers through the system's sync daemon, and a read at launch can keep the main
        // thread waiting until the watchdog ends the app (DIME-IOS-W). It's read on a background queue and
        // what it holds is stored on the main thread.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let values = MainAccount.iCloudValues()
            NSUbiquitousKeyValueStore.default.synchronize()

            DispatchQueue.main.async {
                guard MainAccount.adopt(values, clearingIfMissing: false) else { return }
                self?.objectWillChange.send()
                WidgetReloader.reloadAll()
            }
        }

        // Delivered on the queue that posts it, so the read stays off the main thread too. Only the default
        // store posts this, so it isn't named here: naming it would create it on the main thread.
        NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: nil, queue: nil) { [weak self] notification in
            let changed = notification.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String] ?? []

            guard changed.contains(MainAccount.nameKey) || changed.contains(MainAccount.symbolKey) else {
                return
            }

            let values = MainAccount.iCloudValues()

            DispatchQueue.main.async {
                MainAccount.adopt(values, clearingIfMissing: true)
                self?.objectWillChange.send()
                WidgetReloader.reloadAll()
            }
        }
    }

    // MARK: CloudKit events

    /// CloudKit errors that mean "no account yet" or "deferred, will retry". They're expected, so they stay
    /// breadcrumbs rather than events (DIME-IOS-2): NSCocoaErrorDomain 134400 and 134419.
    private static let expectedCloudKitErrorCodes: Set<Int> = [134_400, 134_419]

    // Counts run on a background context, and only around imports and setup, which are what can remove rows.
    // Exports follow every save, and counting on the main thread for each one waited on the store while
    // CloudKit held it (DIME-IOS-9).
    private static func countsTransactions(around event: NSPersistentCloudKitContainer.Event) -> Bool {
        event.type == .import || event.type == .setup
    }

    private func cloudKitEventStarted(_ event: NSPersistentCloudKitContainer.Event) {
        DataIntegrityLog.breadcrumb("CloudKit event started", tokens: ["type": Self.cloudKitEventToken(event.type)])
        MainThreadActivity.cloudKitEventStarted(event.identifier, type: Self.cloudKitEventToken(event.type))

        guard Self.countsTransactions(around: event) else {
            return
        }

        let id = event.identifier
        cloudKitEventsInProgress.insert(id)

        countTransactionsInBackground { [weak self] count in
            guard let self, let count, self.cloudKitEventsInProgress.contains(id) else {
                return
            }

            self.transactionCountAtCloudKitEventStart[id] = count
        }
    }

    private func cloudKitEventFinished(_ event: NSPersistentCloudKitContainer.Event) {
        let type = Self.cloudKitEventToken(event.type)
        MainThreadActivity.cloudKitEventFinished(event.identifier)
        cloudKitEventsInProgress.remove(event.identifier)
        let transactionsBefore = transactionCountAtCloudKitEventStart.removeValue(forKey: event.identifier)

        var numbers: [String: Int] = [:]
        if let transactionsBefore {
            numbers["transactionsBefore"] = transactionsBefore
        }
        if let end = event.endDate {
            numbers["durationMs"] = Int(end.timeIntervalSince(event.startDate) * 1000)
        }

        if let error = event.error {
            let nsError = error as NSError
            let networkError = CloudSyncStatus.isNetworkError(error)
            let expected = nsError.domain == NSCocoaErrorDomain && Self.expectedCloudKitErrorCodes.contains(nsError.code)
            // A full iCloud (CKError 25 in a partial failure) and a busy server (CKError 6) made up most
            // "CloudKit sync failed" events (DIME-IOS-2Z, DIME-IOS-15, DIME-IOS-3K, DIME-IOS-3P). They stay
            // breadcrumbs; a full iCloud is still reported by the upload backlog.
            let waitingOnICloud = CloudSyncStatus.isWaitingOnICloud(error)
            logger.error("CloudKit event failed: \(nsError.domain, privacy: .public) \(nsError.code, privacy: .public)")
            numbers["code"] = nsError.code

            // Partial failures carry the per-record codes that say what went wrong.
            var tokens = ["type": type, "domain": nsError.domain]
            let partialCodes = DataIntegrityLog.partialErrorCodes(in: error)
            if !partialCodes.isEmpty {
                tokens["partialCodes"] = partialCodes
            }

            let flags = ["network": networkError, "succeeded": false, "expected": expected, "waiting": waitingOnICloud, "storeLoaded": isStoreLoaded]
            DataIntegrityLog.breadcrumb("CloudKit event failed", numbers: numbers, flags: flags, tokens: tokens)

            if !networkError, !expected {
                lastSyncFailure = Date()
            }

            if !networkError, !expected, !waitingOnICloud {
                DataIntegrityLog.captureOnce(
                    key: "ck.sync-failed",
                    message: "CloudKit sync failed",
                    tags: ["sync.error": "\(nsError.domain):\(nsError.code)", "sync.operation": type],
                    fingerprint: ["cloudkit-sync-failed", type, nsError.domain, String(nsError.code)],
                    numbers: numbers,
                    flags: flags,
                    tokens: tokens,
                    // Most partial failures arrived with no per-record codes, so nothing said what failed (DIME-IOS-15).
                    chainOf: error
                )
            }

            if event.type == .setup, !networkError {
                reopenStoreIfCloudKitRemovedIt(afterSetupError: nsError)
            }
        } else {
            DataIntegrityLog.breadcrumb(
                "CloudKit event finished",
                numbers: numbers,
                flags: ["succeeded": event.succeeded],
                tokens: ["type": type]
            )
        }

        if event.type == .import || event.type == .setup {
            let isNetworkError = event.error.map(CloudSyncStatus.isNetworkError) ?? false
            recurringGate.syncEventFinished(isImport: event.type == .import, succeeded: event.succeeded, isNetworkError: isNetworkError)

            if isNetworkError {
                scheduleRecurringFallback()
            }

            updateRecurringTransactionsIfReady()
        }

        guard Self.countsTransactions(around: event), let transactionsBefore else {
            return
        }

        let start = event.startDate
        let end = event.endDate
        let succeeded = event.succeeded

        countTransactionsInBackground { [weak self] transactionsAfter in
            guard let self else {
                return
            }

            // An unreadable count used to be reported as 0, which made a failed read look like every row was gone.
            guard let transactionsAfter else {
                DataIntegrityLog.breadcrumb(
                    "transaction count unreadable after a CloudKit event",
                    numbers: numbers,
                    flags: ["storeLoaded": self.isStoreLoaded],
                    tokens: ["type": type]
                )
                return
            }

            guard transactionsBefore >= 10,
                  transactionsAfter * 2 < transactionsBefore,
                  !Self.bulkDeletionOccurred(from: start, to: end)
            else {
                return
            }

            var dropNumbers = numbers
            dropNumbers["transactions"] = transactionsAfter

            // Which history authors deleted the rows tells a CloudKit purge apart from an ordinary import.
            self.transactionDeletionAuthors(since: start) { authors in
                var tokens = ["type": type]
                for (index, author) in authors.enumerated() {
                    // Not "author": Sentry's scrubber hides any key containing "auth", and DIME-IOS-2G arrived as [Filtered].
                    tokens["deleter\(index + 1)"] = author.name
                    dropNumbers["deleter\(index + 1)Count"] = author.deletes
                }

                DataIntegrityLog.capture(
                    "CloudKit sync reduced the transaction count",
                    numbers: dropNumbers,
                    flags: ["succeeded": succeeded, "storeLoaded": self.isStoreLoaded],
                    tokens: tokens
                )

                // Offer the newest backup now, rather than at the next launch: the drop can come mid-session,
                // after an iCloud account change.
                self.reportLoss(before: transactionsBefore, after: transactionsAfter, source: "cloudKit")
            }
        }
    }

    /// When CloudKit setup fails, the store can be left out of the coordinator, and the app then shows nothing
    /// for the rest of the session. It's opened again without mirroring, so the person's data stays in view.
    private func reopenStoreIfCloudKitRemovedIt(afterSetupError error: NSError) {
        guard !isStoreLoaded, storeLoadFailure == nil else {
            return
        }

        container.persistentStoreDescriptions.first?.cloudKitContainerOptions = nil
        let reloadError = loadStore()

        DataIntegrityLog.capture(
            error,
            message: "Store reopened without iCloud after CloudKit setup removed it",
            flags: ["reopened": reloadError == nil]
        )

        if let reloadError {
            storeFailedToLoad(reloadError)
        } else {
            extensionHistoryToken = container.persistentStoreCoordinator.currentPersistentHistoryToken(fromStores: nil)
        }
    }

    /// Counts transactions on a background context and reports on the main queue. Nil when the count fails.
    private func countTransactionsInBackground(_ completion: @escaping (Int?) -> Void) {
        let context = container.newBackgroundContext()

        context.perform {
            let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
            let count = context.countReportingFailure(for: request)

            DispatchQueue.main.async {
                completion(count)
            }
        }
    }

    /// The history authors that deleted the most transactions since `date`, most first, at most two.
    private func transactionDeletionAuthors(since date: Date, completion: @escaping ([(name: String, deletes: Int)]) -> Void) {
        let context = container.newBackgroundContext()

        context.perform {
            var deletesByAuthor: [String: Int] = [:]
            let request = NSPersistentHistoryChangeRequest.fetchHistory(after: date)

            let result: NSPersistentHistoryResult?
            do {
                result = try context.execute(request) as? NSPersistentHistoryResult
            } catch {
                DataIntegrityLog.readFailed(error, entity: "PersistentHistory", operation: "history")
                result = nil
            }

            if let transactions = result?.result as? [NSPersistentHistoryTransaction] {
                for transaction in transactions {
                    let deletes = (transaction.changes ?? []).filter {
                        $0.changeType == .delete && $0.changedObjectID.entity.name == "Transaction"
                    }.count

                    guard deletes > 0 else {
                        continue
                    }

                    let author = transaction.author ?? transaction.contextName ?? "none"
                    deletesByAuthor[DataIntegrityLog.safeToken(author), default: 0] += deletes
                }
            }

            let top = deletesByAuthor.sorted { $0.value > $1.value }.prefix(2).map { (name: $0.key, deletes: $0.value) }

            DispatchQueue.main.async {
                completion(Array(top))
            }
        }
    }

    // MARK: Writes from extensions

    /// Marks saves made by the widget extension, such as Quick Add, so the app can find them in persistent history.
    private static let extensionAuthor = "extension"
    private var extensionHistoryToken: NSPersistentHistoryToken?

    /// The app's view context only merges its own coordinator's saves by itself. Saves from the widget extension
    /// reach the same file through the app group, so the app reads them from persistent history instead.
    private func observeExtensionWrites(isAppExtension: Bool) {
        if isAppExtension {
            container.viewContext.transactionAuthor = Self.extensionAuthor
            return
        }

        // Opening in the background sets it when the store is open.
        if storeActivity == .ready {
            extensionHistoryToken = container.persistentStoreCoordinator.currentPersistentHistoryToken(fromStores: nil)
        }

        NotificationCenter.default.addObserver(forName: .NSPersistentStoreRemoteChange, object: container.persistentStoreCoordinator, queue: .main) { [weak self] _ in
            self?.mergeExtensionWrites()
        }
    }

    // Main thread only.
    private var isMergingExtensionWrites = false
    private var extensionWritesPending = false
    /// Whether the last read of extension history failed for a moment and is to be tried once more before it's reported.
    private var extensionMergeRetried = false

    /// Every save to the file posts a remote change, CloudKit's included, and this used to read persistent history
    /// and merge each extension transaction on the main thread every time. That hung the app for 11 to 61 seconds
    /// (DIME-IOS-1N). History is now read on a background context, and what changed is merged once. Changes that
    /// arrive meanwhile are read when that finishes.
    private func mergeExtensionWrites() {
        guard let token = extensionHistoryToken else {
            return
        }

        guard !isMergingExtensionWrites else {
            extensionWritesPending = true
            return
        }

        isMergingExtensionWrites = true
        let context = container.newBackgroundContext()

        context.perform { [weak self] in
            let request = NSPersistentHistoryChangeRequest.fetchHistory(after: token)

            if let fetchRequest = NSPersistentHistoryTransaction.fetchRequest {
                fetchRequest.predicate = NSPredicate(format: "%K == %@", #keyPath(NSPersistentHistoryTransaction.author), Self.extensionAuthor)
                request.fetchRequest = fetchRequest
            }

            var inserted: [NSManagedObjectID] = []
            var updated: [NSManagedObjectID] = []
            var deleted: [NSManagedObjectID] = []
            var newestToken: NSPersistentHistoryToken?
            var failure: Error?

            do {
                let result = try context.execute(request) as? NSPersistentHistoryResult

                for transaction in result?.result as? [NSPersistentHistoryTransaction] ?? [] {
                    for change in transaction.changes ?? [] {
                        switch change.changeType {
                        case .insert:
                            inserted.append(change.changedObjectID)
                        case .update:
                            updated.append(change.changedObjectID)
                        case .delete:
                            deleted.append(change.changedObjectID)
                        @unknown default:
                            break
                        }
                    }

                    newestToken = transaction.token
                }
            } catch {
                failure = error
            }

            DispatchQueue.main.async {
                guard let self else {
                    return
                }

                self.isMergingExtensionWrites = false

                if let failure {
                    let nsError = failure as NSError
                    self.logger.error("Reading changes from extensions failed: \(nsError.domain, privacy: .public) \(nsError.code, privacy: .public)")

                    // The file can be unreadable for a few seconds as a Mac wakes (DIME-IOS-8Z). The token hasn't
                    // moved, so a later read still picks up every change; it's reported only if that fails too.
                    if DataIntegrityLog.isTransientReadFailure(failure), !self.extensionMergeRetried {
                        self.extensionMergeRetried = true
                        DataIntegrityLog.breadcrumb("reading changes from extensions waits for a readable store")
                        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                            self?.mergeExtensionWrites()
                        }
                    } else {
                        self.extensionMergeRetried = false
                        DataIntegrityLog.capture(failure, message: "Reading changes from extensions failed")
                    }
                } else if let newestToken {
                    self.extensionMergeRetried = false
                    self.extensionHistoryToken = newestToken
                    NSManagedObjectContext.mergeChanges(
                        fromRemoteContextSave: [NSInsertedObjectsKey: inserted, NSUpdatedObjectsKey: updated, NSDeletedObjectsKey: deleted],
                        into: [self.container.viewContext]
                    )

                    // A widget's or intent's write, which this process exports and backs up like its own.
                    if !(inserted.isEmpty && updated.isEmpty && deleted.isEmpty) {
                        self.syncStatus.noteLocalChange()
                        NotificationCenter.default.post(name: Self.extensionWritesMergedNotification, object: self)
                    }
                }

                if self.extensionWritesPending {
                    self.extensionWritesPending = false
                    self.mergeExtensionWrites()
                }
            }
        }
    }

    /// Changes a failed save left in the context, say before storage was freed up, get another try.
    func retryFailedSave() {
        guard storeActivity == .ready, isStoreLoaded else {
            return
        }

        isSaveFailureAcknowledged = false
        if container.viewContext.hasChanges {
            save()
        }
    }

    func applicationWillEnterForeground() {
        guard storeActivity == .ready, isStoreLoaded else {
            return
        }

        retryFailedSave()
        mergeExtensionWrites()
        // A day can pass with the app in the background; a stall is only noticed when something checks.
        syncStatus.evaluateUploadBacklog()

        if isCloudKitSyncEnabled {
            recurringGate.needsFreshImport()
            scheduleRecurringFallback()
        } else {
            checkForUnexpectedDrop(trigger: "foreground")
        }

        updateRecurringTransactionsIfReady()
    }

    // CloudKit sometimes reports a successful setup and then never imports.
    private func scheduleRecurringFallback() {
        recurringFallback?.cancel()

        let fallback = DispatchWorkItem { [weak self] in
            guard let self else {
                return
            }

            if !self.recurringGate.isOpen, self.isOnline, self.isCloudKitSyncEnabled {
                // People see the sync status for this long, and what's on screen may not be everything yet. A
                // breadcrumb rather than an event: iOS often runs no import at all when nothing changed in iCloud,
                // so this came from thousands of healthy devices once per build (DIME-IOS-2J, DIME-IOS-3E). It
                // still shows beside any sync or data-loss event that follows.
                DataIntegrityLog.breadcrumb(
                    "No iCloud import finished within a minute while online",
                    flags: ["storeLoaded": self.isStoreLoaded]
                )
            }

            self.recurringGate.fallbackElapsed()
            self.updateRecurringTransactionsIfReady()
        }

        recurringFallback = fallback
        DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: fallback)
    }

    // internal variables

    var tipCounter: Int {
        get {
            UserDefaults.standard.integer(forKey: "tipCounter")
        }

        set {
            UserDefaults.standard.set(newValue, forKey: "tipCounter")
        }
    }

    var addedTransaction: Bool {
        get {
            UserDefaults(suiteName: "group.com.rafaelsoh.dime")!.bool(forKey: "newTransactionAdded")
        }

        set {
            UserDefaults(suiteName: "group.com.rafaelsoh.dime")!.set(newValue, forKey: "newTransactionAdded")
        }
    }

    // adding or deleting

    func deleteAll() {
        DataIntegrityLog.breadcrumb("erase all", numbers: integrityCounts())
        UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.set(true, forKey: Self.didEraseAllDataKey)
        UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.set(true, forKey: Self.erasedSinceLastLoadKey)

        let context = container.viewContext
        let fetchRequests: [NSFetchRequest<NSFetchRequestResult>] = [
            Transaction.fetchRequest(),
            TemplateTransaction.fetchRequest(),
            Budget.fetchRequest(),
            MainBudget.fetchRequest(),
            Category.fetchRequest(),
            Account.fetchRequest(),
            GroupMembership.fetchRequest(),
            GroupBudget.fetchRequest(),
            CategoryGroup.fetchRequest()
        ]

        for fetchRequest in fetchRequests {
            fetchRequest.includesPropertyValues = false
            let objects = context.fetchReportingFailure(fetchRequest) as? [NSManagedObject] ?? []
            objects.forEach(context.delete)
        }

        MainAccount.rename(to: "")
        MainAccount.setSymbol(nil)
        save()
    }

    func save() {
        _ = saveChanges()
    }

    /// Only a completed Core Data commit can be acknowledged to a remote caller.
    func saveChanges() -> Bool {
        let context = container.viewContext

        guard context.hasChanges else {
            return false
        }

        // Lets the backup check tell a deliberate bulk delete apart from data going missing.
        let deletedObjects = context.deletedObjects
        var deletedCounts: [String: Int] = [:]
        for object in deletedObjects {
            guard let name = object.entity.name,
                  ["Transaction", "Category", "Budget", "MainBudget", "TemplateTransaction", "CategoryGroup", "GroupBudget", "GroupMembership"].contains(name)
            else {
                continue
            }
            deletedCounts[name, default: 0] += 1
        }

        let deletedTransactions = deletedCounts["Transaction"] ?? 0
        let deletedCategories = deletedCounts["Category"] ?? 0

        do {
            try MainThreadActivity.run("save", entity: nil, file: #fileID, function: #function) {
                try context.save()
            }
            // Deletes made here, one at a time or many, so the integrity checks don't read them as data loss
            // (DIME-IOS-G was someone deleting ten transactions by hand).
            if deletedTransactions > 0, let defaults = UserDefaults(suiteName: "group.com.rafaelsoh.dime") {
                for key in [Self.deletedSinceLastLoadKey, Self.deletedSinceBackupKey, Self.deletedSinceCopyKey] {
                    defaults.set(defaults.integer(forKey: key) + deletedTransactions, forKey: key)
                }
            }

            if deletedCategories > 0 || deletedTransactions >= 10 {
                UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.set(Date.now, forKey: Self.lastBulkDeletionKey)
                DataIntegrityLog.breadcrumb(
                    "bulk delete",
                    numbers: [
                        "transactions": deletedTransactions,
                        "categories": deletedCategories,
                        "budgets": deletedCounts["Budget"] ?? 0,
                        "mainBudgets": deletedCounts["MainBudget"] ?? 0,
                        "templates": deletedCounts["TemplateTransaction"] ?? 0
                    ]
                )
            }

            WidgetReloader.reloadAll()
            syncStatus.noteLocalChange()

            isSaveFailureAcknowledged = false
            if saveFailure != nil {
                saveFailure = nil
            }
            return true
        } catch {
            let nsError = error as NSError
            let outOfSpace = DataIntegrityLog.isOutOfSpace(error)
            logger.error("Saving the view context failed: \(nsError.domain, privacy: .public) \(nsError.code, privacy: .public)")

            let summary = DataIntegrityLog.failureSummary(for: error)
            // Named for what they are: "transactions": 0 on DIME-IOS-89 read as an emptied store, when it was the
            // number of deletes in a save that a full iPhone refused.
            let numbers = [
                "deletedTransactions": deletedTransactions,
                "deletedCategories": deletedCategories,
                "pendingObjects": context.insertedObjects.count + context.updatedObjects.count + context.deletedObjects.count
            ]

            if outOfSpace {
                // A full device isn't a fault in Dime, and the person is told right away. Once per version is enough
                // to see how often it happens; each launch on a full iPhone used to send another.
                if reportedSaveFailures.insert("outOfSpace").inserted {
                    DataIntegrityLog.breadcrumb("saving the view context failed: device storage full", numbers: numbers)
                    DataIntegrityLog.captureOnce(
                        key: "save-out-of-space",
                        message: "Saving failed: device storage full",
                        numbers: numbers,
                        chainOf: error
                    )
                } else {
                    DataIntegrityLog.breadcrumb("saving the view context failed again", numbers: numbers, flags: ["outOfSpace": true])
                }
            } else if reportedSaveFailures.insert("\(summary.domain).\(summary.code)").inserted {
                DataIntegrityLog.capture(nsError, message: "Saving the view context failed", numbers: numbers, flags: ["outOfSpace": outOfSpace])
            } else {
                DataIntegrityLog.breadcrumb("saving the view context failed again", numbers: numbers, flags: ["outOfSpace": outOfSpace])
            }

            // The app's own saves are on the main thread; an extension has no one to tell.
            if !isAppExtension, Thread.isMainThread, !isSaveFailureAcknowledged, saveFailure == nil {
                saveFailure = SaveFailure(isOutOfSpace: outOfSpace)
            }
            return false
        }
    }

    /// The person has seen the save failure. It isn't shown again until a save succeeds or the app returns.
    func acknowledgeSaveFailure() {
        isSaveFailureAcknowledged = true
        saveFailure = nil
    }

    /// Takes back objects that were inserted and couldn't be saved, so a later save doesn't add them after all. The
    /// alert about the failure goes too when nothing else is waiting: the caller says what happened.
    func discardUnsaved(_ objects: [NSManagedObject]) {
        let context = container.viewContext
        for object in objects where !object.isGone {
            context.delete(object)
        }
        context.processPendingChanges()

        // An account or category the objects were linked to can stay marked as updated with nothing changed.
        if context.insertedObjects.isEmpty, context.deletedObjects.isEmpty,
           context.updatedObjects.allSatisfy({ !$0.hasPersistentChangedValues }) {
            // hasChanges can stay set with nothing left to write; an empty save clears it.
            if context.hasChanges {
                try? context.save()
            }
            saveFailure = nil
        }
    }

    /// Deletes a category. Its transactions and Quick Add templates either move first (to another
    /// category, or to none) or are deleted with it, per `fate`. Its budget is always deleted.
    func deleteCategory(_ category: Category, fate: DeleteCategoryFate) {
        guard category.managedObjectContext != nil, !category.isDeleted else {
            return
        }

        if case let .move(to: destination) = fate {
            // A destination deleted meanwhile (say, on another device) leaves them without a category.
            let target = destination.flatMap { $0.managedObjectContext == nil || $0.isDeleted ? nil : $0 }

            for transaction in category.transactions as? Set<Transaction> ?? [] {
                transaction.category = target
            }

            for template in category.templates as? Set<TemplateTransaction> ?? [] {
                template.category = target
            }
        }

        container.viewContext.delete(category)
        save()
    }

    /// Deletes a transaction, and both legs when it's a transfer: one leg alone would show money
    /// leaving or arriving in an account with nothing on the other side.
    func deleteTransaction(_ transaction: Transaction) {
        // The other leg may already be gone, such as deleted by sync; only one that's still here is deleted.
        if !transaction.isGone, let counterpart = transaction.transferCounterpart, !counterpart.isGone {
            container.viewContext.delete(counterpart)
        }

        // A payment towards a debt takes the interest logged with it.
        if !transaction.isGone, transaction.isTransfer {
            deleteInterestCharges(forTransfer: transaction.transferID)
        }

        delete(transaction)
    }

    /// Deletes and saves, unless sync from another device already deleted it while a sheet or menu was open.
    /// Deleting an object that has no context any more throws.
    func delete(_ object: NSManagedObject) {
        guard !object.isGone else {
            return
        }

        container.viewContext.delete(object)
        save()
    }

    /// Logs the occurrences of a recurring transaction that are due by today, telling `inserted` about each.
    @discardableResult
    func updateRecurringTransaction(transaction: Transaction, inserted: (Transaction) -> Void = { _ in }) -> Bool {
        guard (1 ... 3).contains(transaction.recurringType) else {
            return false
        }

        let calendar = Calendar.current

        guard let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date.now)) else {
            return false
        }

        guard var occurrenceDate = transaction.recurrenceDate(after: transaction.day ?? Date.now) else {
            // Its end date leaves nothing more to log.
            transaction.clearRecurrence()
            if let counterpart = transaction.transferCounterpart, !counterpart.isGone { counterpart.clearRecurrence() }
            save()
            return true
        }

        guard occurrenceDate < startOfTomorrow else {
            return false
        }

        if transaction.isTransfer {
            // A CloudKit import can deliver the legs separately. Wait for the pair before advancing either.
            guard let counterpart = transaction.transferCounterpart, counterpart.income != transaction.income else { return false }
            let incoming = transaction.income ? transaction : counterpart
            let outgoing = transaction.income ? counterpart : transaction
            return catchUpTransfer(incoming: incoming, outgoing: outgoing, before: startOfTomorrow, inserted: inserted)
        }

        while occurrenceDate < startOfTomorrow {
            // Nil after the last payment, which then doesn't repeat.
            let followingDate = transaction.recurrenceDate(after: occurrenceDate)
            let occurrence = insertOccurrence(of: transaction, on: occurrenceDate, carriesRecurrence: followingDate.map { $0 >= startOfTomorrow } ?? false)
            inserted(occurrence)
            guard let upcomingDate = followingDate, upcomingDate > occurrenceDate else { break }
            occurrenceDate = upcomingDate
        }

        transaction.clearRecurrence()
        save()
        return true
    }

    private func catchUpTransfer(incoming: Transaction, outgoing: Transaction, before end: Date, inserted: (Transaction) -> Void) -> Bool {
        guard incoming.recurringType > 0, outgoing.recurringType > 0 else { return false }
        var source = outgoing
        var destination = incoming
        let converter = currencyConverter
        var date = incoming.nextTransactionDate

        while date < end {
            // Nil after the last payment, which then doesn't repeat.
            let next = destination.recurrenceDate(after: date)
            if let next, next <= date { break }
            if let account = incoming.account, account.isGoal || account.isDebt {
                // Include earlier payments, their interest and any other charges since the last installment.
                guard let balance = account.recordedBalance(using: converter, asOf: date),
                      balance.report.isComplete,
                      account.ledgerConverter(from: converter).convert(incoming.amount, from: incoming.currencyCode, on: date) != nil
                else { break } // The latest complete pair still carries the schedule for a later retry.
                if Self.isDone(account, atBalance: balance.value) {
                    source.clearRecurrence()
                    destination.clearRecurrence()
                    break
                }
            }

            let newSource = insertOccurrence(of: source, on: date, carriesRecurrence: next != nil)
            let newDestination = insertOccurrence(of: destination, on: date, carriesRecurrence: next != nil)
            if let seed = incoming.transferID {
                let id = Self.occurrenceTransferID(of: seed, on: date)
                newSource.transferID = id
                newDestination.transferID = id
            }
            source.clearRecurrence()
            destination.clearRecurrence()
            inserted(newSource)
            inserted(newDestination)
            logInterest(forPayment: newDestination, using: converter)
            source = newSource
            destination = newDestination
            guard let following = next else { break }
            date = following
        }

        save()
        return incoming.recurringType == 0
    }

    /// Whether a goal is reached, or a debt paid off, at this balance, so repeating transfers into it stop.
    /// A monthly goal never is: it starts again each month.
    static func isDone(_ account: Account, atBalance balance: Double) -> Bool {
        if account.isGoal {
            return !account.repeatsMonthly && account.targetAmount > 0 && balance >= account.targetAmount - 0.005
        }
        if account.isDebt {
            return -balance < 0.005
        }
        return false
    }

    private func insertOccurrence(of transaction: Transaction, on date: Date, carriesRecurrence: Bool) -> Transaction {
        let occurrence = Transaction(context: container.viewContext)
        occurrence.note = transaction.wrappedNote
        // Each leg of a recurring transfer logs its own occurrence; the two pair up under an id worked out
        // from the transfer and the date, so neither leg has to wait for the other to sync.
        occurrence.transferID = transaction.transferID.map { Self.occurrenceTransferID(of: $0, on: date) }
        occurrence.category = transaction.isTransfer ? nil : transaction.category
        occurrence.account = transaction.account
        occurrence.amount = transaction.wrappedAmount
        // A missing currency would follow later changes of the main currency, so new rows always name one.
        occurrence.currencyCode = transaction.currencyCode ?? mainCurrency
        occurrence.date = date
        occurrence.id = UUID()
        occurrence.income = transaction.income
        occurrence.day = date

        let calendar = Calendar(identifier: .gregorian)

        let dateComponents = calendar.dateComponents([.month, .year], from: date)

        occurrence.month = calendar.date(from: dateComponents)

        occurrence.onceRecurring = true

        if carriesRecurrence {
            occurrence.recurringType = transaction.recurringType
            occurrence.recurringCoefficient = transaction.recurringCoefficient
            occurrence.recurrenceEnd = transaction.recurrenceEnd
            if transaction.recurringType == 3, transaction.recurrenceMonthDay > 28 {
                occurrence.recurrenceDay = Int16(transaction.recurrenceMonthDay)
            }
        } else {
            occurrence.recurringType = 0
        }

        // Queued for a category once it's saved, unless the user left the recurring one without a category.
        if !occurrence.isTransfer {
            autoCategoryQueue.addOccurrence(occurrence, of: transaction)
        }

        return occurrence
    }

    /// The transfer id both legs of a recurring transfer's occurrence on `date` share. The same on every
    /// device, so legs logged separately, even on different devices, still make one transfer.
    static func occurrenceTransferID(of transferID: UUID, on date: Date) -> UUID {
        let seed = "\(transferID.uuidString)|\(Int64(date.timeIntervalSinceReferenceDate.rounded()))"
        var bytes = Array(SHA256.hash(data: Data(seed.utf8)).prefix(16))
        // Marked as a name-based UUID (version 5 layout, RFC 4122 variant).
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// Stops a transaction recurring, and both legs of a recurring transfer, so neither keeps logging its side.
    func stopRecurring(_ transaction: Transaction) {
        guard !transaction.isGone else {
            return
        }

        transaction.clearRecurrence()

        if let counterpart = transaction.transferCounterpart, !counterpart.isGone {
            counterpart.clearRecurrence()
        }

        save()
    }

    /// Whether changes to this one can be kept apart from the payments after it. A repeating transfer changes as a
    /// whole: its interest and its goal or debt go by the payment it was logged with.
    func canSplitRecurrence(of transaction: Transaction) -> Bool {
        !transaction.isGone && !transaction.isTransfer && (1 ... 3).contains(transaction.recurringType)
    }

    /// Adds the payment after this one ahead of time and moves the repeat to it, so either can change or be deleted
    /// without the other. It's an upcoming transaction like any other until its day comes. Nil when this was the
    /// last one, which then stops repeating. Doesn't save.
    @discardableResult
    func splitRecurrence(of transaction: Transaction) -> Transaction? {
        guard canSplitRecurrence(of: transaction) else { return nil }
        var next: Transaction?
        if let date = transaction.recurrenceDate(after: transaction.day ?? Date.now) {
            let following = transaction.recurrenceDate(after: date)
            next = insertOccurrence(of: transaction, on: date, carriesRecurrence: following != nil)
        }
        transaction.clearRecurrence()
        return next
    }

    /// Deletes one payment of a repeating transaction; the ones after it are still logged.
    /// Returns the next one, which was added to carry on the repeat.
    @discardableResult
    func deleteKeepingRecurrence(_ transaction: Transaction) -> Transaction? {
        let next = splitRecurrence(of: transaction)
        deleteTransaction(transaction)
        return next
    }

    /// Deletes the payment after this one, which hasn't been logged yet. This one stays, and so do the later ones.
    /// Returns the one after it, which was added to carry on the repeat.
    @discardableResult
    func skipNextPayment(of transaction: Transaction) -> Transaction? {
        // Added first, so it's that one that goes.
        guard let next = splitRecurrence(of: transaction) else {
            save()
            return nil
        }
        return deleteKeepingRecurrence(next)
    }

    /// Versions before 3.3 don't know about end dates. When one of them logs a payment on another device, the new
    /// payment repeats without the end date, which stays behind on the one before. This moves it back to where the
    /// repeat is now.
    private func repairRecurrences() {
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = NSPredicate(format: "%K = 0 AND (%K != nil OR %K > 0)", #keyPath(Transaction.recurringType),
                                        #keyPath(Transaction.recurrenceEnd), #keyPath(Transaction.recurrenceDay))
        let left = results(for: request)
        guard !left.isEmpty else { return }

        for transaction in results(for: fetchRequestForRecurringTransactions(includingTransfers: true)) where transaction.recurrenceEnd == nil && transaction.recurrenceDay == 0 {
            // Logged by Dime rather than typed in: those are at the start of their day.
            guard transaction.onceRecurring, let day = transaction.day, transaction.date == day,
                  let previous = left.first(where: { ($0.recurrenceEnd != nil || $0.recurrenceDay > 0) && $0.isBefore(day, inSeriesOf: transaction) }) else { continue }
            transaction.recurrenceEnd = previous.recurrenceEnd
            transaction.recurrenceDay = previous.recurrenceDay
            previous.clearRecurrence()
        }
    }

    func updateRecurringTransactions() {
        let calendar = Calendar.current

        guard let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date.now)) else {
            return
        }

        repairRecurrences()

        var loggedIDs = Set<UUID>()

        for transaction in results(for: fetchRequestForRecurringTransactions(includingTransfers: true)) {
            // Sync could duplicate a recurring transaction under the same id. Once one copy has logged an
            // occurrence, retire the other copies instead of letting each of them log it again.
            if let id = transaction.id, loggedIDs.contains(id) {
                if transaction.nextTransactionDate < startOfTomorrow {
                    transaction.clearRecurrence()
                }

                continue
            }

            if updateRecurringTransaction(transaction: transaction), let id = transaction.id {
                loggedIDs.insert(id)
            }
        }

        save()
    }

    var isDataCurrentWithICloud: Bool {
        recurringGate.isOpen
    }

    func updateRecurringTransactionsIfReady() {
        // The account check can open the gate before the store has finished opening.
        guard recurringGate.isOpen, storeActivity == .ready, isStoreLoaded else {
            return
        }

        updateRecurringTransactions()
        NotificationCenter.default.post(name: Self.dataIsCurrentNotification, object: self)
    }

    func updateBudgetDates() {
        let budgets = results(for: fetchRequestForBudgets())
        let mainBudget = results(for: fetchRequestForMainBudget())

        budgets.forEach { budget in
            while budget.endDate <= Date.now, budget.endDate > budget.wrappedDate {
                budget.startDate = budget.endDate
            }
        }

        mainBudget.forEach { budget in
            while budget.endDate <= Date.now, budget.endDate > budget.wrappedDate {
                budget.startDate = budget.endDate
            }
        }

        // Group budgets move on to the current period the same way. Only the budget's own dates are written.
        let groupBudgets = (try? container.viewContext.fetch(NSFetchRequest<GroupBudget>(entityName: "GroupBudget"))) ?? []
        groupBudgets.forEach { budget in
            while budget.endDate <= Date.now, budget.endDate > budget.wrappedDate {
                budget.startDate = budget.endDate
            }
        }

        save()
    }

    func newTransaction(note: String, category: Category?, income: Bool, amount: Double, currencyCode: String? = nil, account: Account? = nil, date: Date, repeatType: Int, repeatCoefficient: Int, repeatEnd: Date? = nil, delay _: Bool, inserted: (Transaction) -> Void = { _ in }) -> Transaction {
        let transaction = insertTransaction(note: note, category: category, income: income, amount: amount, currencyCode: currencyCode, account: account, date: date, repeatType: repeatType, repeatCoefficient: repeatCoefficient, repeatEnd: repeatEnd, inserted: inserted)

        save()

        // Shortcuts, automations and Quick Add log through here, in the app or in a widget. Imports don't,
        // so they never queue thousands of transactions at once.
        autoCategoryQueue.add([transaction])

        return transaction
    }

    /// Logs a transaction from Shortcuts, inserted and saved on a background context. Returns its ID; throws
    /// when it couldn't be saved, so the action doesn't say it was logged.
    ///
    /// The action runs on the main actor, and saving in the view context waited there on a slow disk write for
    /// 2–3 seconds (DIME-IOS-Y). The action always logs at the current time, so a recurring transaction has no
    /// earlier occurrences to fill in here; the app catches up on recurring transactions as usual.
    @available(iOS 16, *)
    @MainActor
    func newTransactionInBackground(note: String, categoryID: NSManagedObjectID?, income: Bool, amount: Double, currencyCode: String?, accountID: NSManagedObjectID? = nil, repeatType: Int) async throws -> NSManagedObjectID {
        let author = container.viewContext.transactionAuthor
        let mergePolicy = container.viewContext.mergePolicy
        let mainCurrency = self.mainCurrency
        let categoryQueue = self.autoCategoryQueue
        let syncStatus = self.syncStatus

        let objectID: NSManagedObjectID = try await withCheckedThrowingContinuation { continuation in
            container.performBackgroundTask { context in
                context.transactionAuthor = author
                context.mergePolicy = mergePolicy

                let category = categoryID.flatMap { try? context.existingObject(with: $0) as? Category }
                // No account, or one deleted meanwhile, is Main.
                let account = accountID.flatMap { try? context.existingObject(with: $0) as? Account }.flatMap { $0.isDeleted ? nil : $0 }
                // Left empty, it's the account's currency, which is the main currency for Main.
                let resolvedCurrency = currencyCode ?? AccountChoice(account).currency(mainCurrency: mainCurrency)
                let transaction = Transaction(context: context)
                Self.fill(transaction, note: note, category: category, income: income, amount: amount, currencyCode: resolvedCurrency, account: account, date: Date.now, repeatType: repeatType, repeatCoefficient: 1)

                do {
                    try context.save()
                    syncStatus.noteLocalChange()
                    // Auto-Categorise: queued for Apple Intelligence, like any other new transaction.
                    categoryQueue.add([transaction])
                    continuation.resume(returning: transaction.objectID)
                } catch {
                    let nsError = error as NSError
                    DataIntegrityLog.capture(nsError, message: "Saving a Shortcuts transaction failed", flags: ["outOfSpace": DataIntegrityLog.isOutOfSpace(error)])
                    context.rollback()
                    continuation.resume(throwing: CustomError.coreDataSave)
                }
            }
        }

        WidgetReloader.reloadAll()
        return objectID
    }

    /// Inserts a transaction without saving, so imports can save many at once. No account means Main.
    /// `inserted` gets each repeat already due that was logged along with it, for a backdated one.
    func insertTransaction(note: String, category: Category?, income: Bool, amount: Double, currencyCode: String? = nil, account: Account? = nil, date: Date, repeatType: Int = 0, repeatCoefficient: Int = 1, repeatEnd: Date? = nil, inserted: (Transaction) -> Void = { _ in }) -> Transaction {
        let transaction = Transaction(context: container.viewContext)
        Self.fill(transaction, note: note, category: category, income: income, amount: amount, currencyCode: currencyCode ?? currencyForNewTransaction(in: AccountChoice(account)), account: account, date: date, repeatType: repeatType, repeatCoefficient: repeatCoefficient, repeatEnd: repeatEnd)

        if repeatType > 0 {
            updateRecurringTransaction(transaction: transaction, inserted: inserted)
        }

        return transaction
    }

    /// A new transaction's values, in whichever context it was inserted. Recurrences are set up but not filled in.
    private static func fill(_ transaction: Transaction, note: String, category: Category?, income: Bool, amount: Double, currencyCode: String, account: Account?, date: Date, repeatType: Int, repeatCoefficient: Int, repeatEnd: Date? = nil) {
        // Left empty, not filled with the category's name: displayTitle shows that, and follows a rename.
        transaction.note = note.trimmingCharacters(in: .whitespacesAndNewlines)

        transaction.income = income
        transaction.category = category
        transaction.account = account

        transaction.amount = amount
        transaction.currencyCode = currencyCode
        transaction.date = date
        transaction.id = UUID()

        let calendar = Calendar(identifier: .gregorian)

        transaction.day = calendar.date(bySettingHour: 0, minute: 0, second: 0, of: date) ?? Date.now

        let dateComponents = calendar.dateComponents([.month, .year], from: date)

        transaction.month = calendar.date(from: dateComponents) ?? Date.now

        if repeatType > 0 {
            transaction.onceRecurring = true
            transaction.recurringType = Int16(repeatType)
            transaction.recurringCoefficient = Int16(repeatCoefficient)
            transaction.recurrenceEnd = repeatEnd
        }
    }

    // MARK: Quick Add templates

    /// Templates in the order Settings and the widgets show them.
    func quickAddTemplates() -> [TemplateTransaction] {
        let request: NSFetchRequest<TemplateTransaction> = TemplateTransaction.fetchRequest()
        // The widget extension holds on to its context, and the app edits templates from another process.
        request.shouldRefreshRefetchedObjects = true

        // Several devices can sync templates with the same order, so the id breaks ties the same way on each.
        return results(for: request).sorted {
            ($0.order, $0.id?.uuidString ?? "") < ($1.order, $1.id?.uuidString ?? "")
        }
    }

    /// The template a widget button names, read fresh from the store. Nil when it has since been deleted.
    func quickAddTemplate(withURI uri: URL) -> TemplateTransaction? {
        guard let objectID = container.persistentStoreCoordinator.managedObjectID(forURIRepresentation: uri) else {
            return nil
        }

        let request: NSFetchRequest<TemplateTransaction> = TemplateTransaction.fetchRequest()
        request.predicate = NSPredicate(format: "self == %@", objectID)
        request.shouldRefreshRefetchedObjects = true
        request.fetchLimit = 1

        return results(for: request).first
    }

    var canAddQuickAddTemplate: Bool {
        quickAddTemplates().count < TemplateTransaction.quickAddLimit
    }

    var nextQuickAddOrder: Int16 {
        (quickAddTemplates().map(\.order).max() ?? -1) + 1
    }

    /// Adds a template with a transaction's details. They aren't linked: changing or deleting one never touches the other.
    @discardableResult
    func addQuickAddTemplate(from transaction: Transaction) -> TemplateTransaction? {
        guard canAddQuickAddTemplate else {
            return nil
        }

        // Worked out before inserting, or the new template counts itself.
        let order = nextQuickAddOrder
        let template = TemplateTransaction(context: container.viewContext)
        template.id = UUID()
        template.order = order
        template.note = transaction.note
        template.amount = transaction.amount
        template.income = transaction.income
        template.category = transaction.category
        template.currencyCode = transaction.currencyCode
        template.account = transaction.account

        save()

        return template
    }

    func deleteQuickAddTemplate(_ template: TemplateTransaction) {
        guard !template.isGone else {
            return
        }

        container.viewContext.delete(template)

        // Number the rest from 0 again, so new templates always go at the end.
        for (index, remaining) in quickAddTemplates().filter({ $0 != template }).enumerated() where remaining.order != Int16(index) {
            remaining.order = Int16(index)
        }

        save()
    }

    /// Moves templates the way `List.onMove` describes, then numbers them all from 0.
    func moveQuickAddTemplates(fromOffsets source: IndexSet, toOffset destination: Int) {
        var templates = quickAddTemplates()
        templates.move(fromOffsets: source, toOffset: destination)

        for (index, template) in templates.enumerated() where template.order != Int16(index) {
            template.order = Int16(index)
        }

        save()
    }

    /// Puts the templates in the order they were dragged into, numbered from 0.
    func reorderQuickAddTemplates(_ ordered: [TemplateTransaction]) {
        guard Set(ordered) == Set(quickAddTemplates()) else { return }

        for (index, template) in ordered.enumerated() where template.order != Int16(index) {
            template.order = Int16(index)
        }

        save()
    }

    /// Logs a transaction now with the template's details. It keeps no link to the template.
    @discardableResult
    func logQuickAddTemplate(_ template: TemplateTransaction) -> Transaction {
        newTransaction(note: template.wrappedNote, category: template.category, income: template.income, amount: template.amount, currencyCode: template.currencyCode ?? mainCurrency, account: template.account, date: Date.now, repeatType: 0, repeatCoefficient: 1, delay: false)
    }

    // MARK: Accounts

    /// The user's accounts in their order. Main isn't one of them: it's every transaction without an account.
    func accounts() -> [Account] {
        let request: NSFetchRequest<Account> = Account.fetchRequest()

        return Account.sortedForDisplay(results(for: request))
    }

    /// Main first, then the user's accounts.
    func accountChoices() -> [AccountChoice] {
        [.main] + accounts().map(AccountChoice.account)
    }

    func accountCount() -> Int {
        let request: NSFetchRequest<Account> = Account.fetchRequest()
        return container.viewContext.countReportingFailure(for: request) ?? 0
    }

    enum AccountNameError {
        case none, missingName, duplicateName
    }

    func accountNameCheck(_ name: String, editing: AccountChoice? = nil) -> AccountNameError {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmed.isEmpty else {
            return .missingName
        }

        let taken = accountChoices()
            .filter { $0 != editing }
            .contains { $0.name.compare(trimmed, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }

        return taken ? .duplicateName : .none
    }

    /// Adds an account. Without `symbol`, its icon is guessed from its name.
    @discardableResult
    func addAccount(named name: String, symbol: String? = nil) -> Account {
        // Worked out before inserting, or the new account counts itself.
        let order = (accounts().map(\.order).max() ?? -1) + 1

        let account = Account(context: container.viewContext)
        account.id = UUID()
        account.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        account.symbol = symbol ?? AccountIcons.guess(for: name)
        account.dateCreated = Date.now
        account.order = order

        save()

        return account
    }

    /// Renames an account and, with `symbol`, changes its icon.
    func renameAccount(_ choice: AccountChoice, to name: String, symbol: String? = nil) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)

        switch choice {
        case .main:
            MainAccount.rename(to: trimmed)
            if let symbol {
                MainAccount.setSymbol(symbol)
            }
            objectWillChange.send()
            WidgetReloader.reloadAll()
        case let .account(account):
            // Sync can delete it while its editor is open.
            guard !account.isDeleted, account.managedObjectContext != nil else { return }
            account.name = trimmed
            if let symbol {
                account.symbol = symbol
            }
            save()
        }
    }

    /// Sets the currency an account's balance is kept in. Its transactions keep their own currencies, and its
    /// starting balance, target and payment are read in the new currency. Main is always in the main currency.
    /// An account without a currency that's set to the main currency stays without one, so it keeps following
    /// the main currency.
    func setCurrency(_ currencyCode: String, of choice: AccountChoice, convertingStoredAmounts: Bool = false) {
        guard let account = choice.account, !account.isDeleted, account.managedObjectContext != nil else { return }

        let code = currencyCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !code.isEmpty else { return }

        if account.currencyCode == nil, code == mainCurrency.uppercased() {
            return
        }
        let previous = account.currency(mainCurrency: mainCurrency)
        guard account.currencyCode?.uppercased() != code else { return }

        // Converting moves the amounts Dime keeps for the account itself (what was in it before Dime, a goal's
        // target, a debt's payment) to the new currency at the latest rate. Its transactions keep their own
        // currencies either way, so its balance follows on its own.
        if convertingStoredAmounts, previous != code,
           let rate = currencyConverter.rate(from: previous, to: code, on: .now) {
            let scale = pow(10, Double(CurrencyDigits.fractionDigits(for: code)))
            func converted(_ amount: Double) -> Double { (amount * rate * scale).rounded() / scale }
            account.startingBalance = converted(account.startingBalance)
            account.targetAmount = converted(account.targetAmount)
            account.paymentAmount = converted(account.paymentAmount)
        }
        account.currencyCode = code
        save()
        // Its balance needs the latest rates, and the rates of the days it holds other currencies.
        refreshExchangeRates()
        WidgetReloader.reloadAll()
    }

    /// Changes Main's icon alone, such as when a backup brings it back.
    func setMainAccountSymbol(_ symbol: String) {
        MainAccount.setSymbol(symbol)
        objectWillChange.send()
    }

    /// The source legs of transfers that would have both sides in the destination after a move.
    func transfersCollapsing(from account: Account, to destination: AccountChoice) -> [Transaction] {
        (account.transactions as? Set<Transaction> ?? []).filter { leg in
            guard !leg.isGone, let other = leg.transferCounterpart, !other.isGone else { return false }
            return other.accountChoice == destination || other.account == account
        }
    }

    func deleteAccount(_ account: Account, fate: DeleteAccountFate = .move(to: .main)) {
        guard !account.isGone else { return }

        let context = container.viewContext
        let transactions = account.transactions as? Set<Transaction> ?? []
        let templates = account.templates as? Set<TemplateTransaction> ?? []

        let legsToDelete: [Transaction]
        switch fate {
        case let .move(to: destination):
            let target = destination.account.flatMap {
                !$0.isGone && $0 != account && $0.managedObjectContext === context ? $0 : nil
            }
            if account.isGoal || account.isDebt {
                // Money put into a goal, or paid towards a debt, goes back to where it came from, whichever account
                // that was: as the delete sheet says. Moved to Main instead, it left the other account for good.
                legsToDelete = (account.transactions as? Set<Transaction> ?? []).filter { leg in
                    !leg.isGone && leg.isTransfer
                }
            } else {
                legsToDelete = transfersCollapsing(from: account, to: AccountChoice(target))
            }

            for transaction in transactions where !transaction.isGone {
                transaction.account = target
            }

            for template in templates where !template.isGone {
                template.account = target
            }
        case .delete:
            legsToDelete = Array(transactions)
            for template in templates where !template.isGone {
                context.delete(template)
            }
        }

        // Collect both legs before deleting either. Save the account and its contents together.
        let transactionsToDelete = Set(legsToDelete + legsToDelete.compactMap { $0.transferCounterpart })
        for transaction in transactionsToDelete where !transaction.isGone {
            // A debt's payments that go take the interest logged with them.
            deleteInterestCharges(forTransfer: transaction.transferID)
            context.delete(transaction)
        }

        if AccountPreferences.lastUsed(among: accounts()) == .account(account) {
            AccountPreferences.record(.main)
        }

        context.delete(account)
        save()
    }

    /// Moves accounts the way `List.onMove` describes, then numbers them all from 0. Main always stays first.
    /// `displayed` is the list the offsets refer to; it defaults to `accounts()`.
    func moveAccounts(_ displayed: [Account]? = nil, fromOffsets source: IndexSet, toOffset destination: Int) {
        var ordered = displayed ?? accounts()
        ordered.move(fromOffsets: source, toOffset: destination)

        for (index, account) in ordered.enumerated() where account.order != Int64(index) {
            account.order = Int64(index)
        }

        save()
    }

    /// How many transactions an account has, transfers included.
    func transactionCount(in choice: AccountChoice) -> Int {
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = choice.predicate
        return container.viewContext.countReportingFailure(for: request) ?? 0
    }

    // MARK: Transfers

    /// Saves a transfer between two accounts as an outgoing and an incoming leg sharing a transfer id.
    ///
    /// With `editing`, that transaction becomes one of the legs: a transfer keeps its id, an ordinary transaction
    /// becomes the outgoing leg of a new transfer. A missing other leg is recreated, so a transfer that lost
    /// its other half ends up whole again.
    ///
    /// A recurring transfer repeats on both legs, and occurrences already due are logged straight away, each
    /// as a transfer of its own and told to `inserted`.
    @discardableResult
    func saveTransfer(editing leg: Transaction? = nil, from: AccountChoice, to: AccountChoice, amount: Double, currencyCode: String, date: Date, note: String, repeatType: Int = 0, repeatCoefficient: Int = 1, repeatEnd: Date? = nil, inserted: (Transaction) -> Void = { _ in }) -> (outgoing: Transaction, incoming: Transaction) {
        let legs = stageTransfer(editing: leg, from: from, to: to, amount: amount, currencyCode: currencyCode,
                                 date: date, note: note, repeatType: repeatType, repeatCoefficient: repeatCoefficient, repeatEnd: repeatEnd,
                                 inserted: inserted)
        save()
        return legs
    }

    /// For Shortcuts: saves a new transfer, or throws and takes it back out of the view context, so the action never
    /// says it was added when nothing was saved.
    ///
    /// An action may run in a copy of Dime that iOS started in the background days ago, where no one sees the save
    /// failure alert. In 2.1.3 a failed save was ignored and stayed in the view context, so every later save
    /// failed too: automations kept saying "logged" while nothing new reached the store. Left in, the unsaved
    /// transfer would also be saved later alongside the one the person logs again.
    @available(iOS 16, *)
    @discardableResult
    func saveTransferForShortcut(from: AccountChoice, to: AccountChoice, amount: Double, currencyCode: String, date: Date) throws -> (outgoing: Transaction, incoming: Transaction) {
        let context = container.viewContext
        let pendingInserted = context.insertedObjects
        let pendingUpdated = context.updatedObjects
        let pendingDeleted = context.deletedObjects

        let legs = stageTransfer(from: from, to: to, amount: amount, currencyCode: currencyCode, date: date, note: "")
        context.processPendingChanges()
        // Interest is inserted with the legs.
        let introduced = context.insertedObjects.subtracting(pendingInserted)

        guard saveChanges() else {
            for case let transaction as Transaction in introduced {
                autoCategoryQueue.forgetUncategorised(transaction)
            }

            // Linking the new records also updated the goal or debt, and the failed save can leave that update in
            // conflict, so the next save (including the one when Dime returns to the foreground) would fail too.
            var toRefresh = context.updatedObjects.subtracting(pendingUpdated)
            for account in [from.account, to.account].compactMap({ $0 }) where !pendingUpdated.contains(account) {
                toRefresh.insert(account)
            }

            for object in introduced where object.managedObjectContext != nil {
                context.delete(object)
            }
            context.processPendingChanges()

            // A failed save can already have given the new records permanent ids, and then deleting them is
            // recorded as a pending delete of a row that was never written. Refreshing drops that delete. Then the
            // records they were linked to go back to their stored values, until nothing this transfer touched is
            // left. Edits the person already had stay.
            for _ in 0..<3 {
                toRefresh.formUnion(context.updatedObjects.subtracting(pendingUpdated))
                toRefresh.formUnion(context.deletedObjects.subtracting(pendingDeleted))
                for object in toRefresh where object.managedObjectContext != nil {
                    context.refresh(object, mergeChanges: false)
                }
                context.processPendingChanges()
                if context.updatedObjects.subtracting(pendingUpdated).isEmpty,
                   context.deletedObjects.subtracting(pendingDeleted).isEmpty,
                   context.insertedObjects.subtracting(pendingInserted).isEmpty {
                    break
                }
            }

            // The alert says the changes are still here and will be tried again. When nothing is left, that was
            // this transfer, which has been taken back, and the shortcut reports the failure itself.
            context.processPendingChanges()
            if context.insertedObjects.isEmpty, context.updatedObjects.isEmpty, context.deletedObjects.isEmpty {
                // hasChanges can stay set with nothing left to write; an empty save clears it.
                if context.hasChanges {
                    try? context.save()
                }
                saveFailure = nil
            }
            throw CustomError.coreDataSave
        }

        return legs
    }

    /// Build both legs and any interest in one context. The caller commits the complete change once.
    func stageTransfer(editing leg: Transaction? = nil, from: AccountChoice, to: AccountChoice,
                       amount: Double, currencyCode: String, date: Date, note: String,
                       repeatType: Int = 0, repeatCoefficient: Int = 1, repeatEnd: Date? = nil, newTransferID: UUID = UUID(),
                       inserted: (Transaction) -> Void = { _ in }) -> (outgoing: Transaction, incoming: Transaction) {
        let context = container.viewContext
        let transferID = leg?.transferID ?? newTransferID
        let counterpart = leg?.transferCounterpart

        // The payment as it was, for the interest logged with it.
        let previousPayment: (account: Account?, amount: Double, currencyCode: String?, date: Date?)? = {
            guard let leg, leg.isTransfer, let paid = leg.income ? leg : counterpart else { return nil }
            return (paid.account, paid.amount, paid.currencyCode, paid.date)
        }()
        let hadInterest = leg?.transferID.map { !interestCharges(forTransfer: $0).isEmpty } ?? false

        let outgoing: Transaction
        let incoming: Transaction

        if let leg, leg.isTransfer, leg.income {
            incoming = leg
            outgoing = counterpart ?? Transaction(context: context)
        } else if let leg {
            outgoing = leg
            incoming = counterpart ?? Transaction(context: context)
        } else {
            outgoing = Transaction(context: context)
            incoming = Transaction(context: context)
        }

        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)

        // An account deleted meanwhile, such as by sync, can't be linked; what was in it is in Main now.
        func linkable(_ choice: AccountChoice) -> Account? {
            choice.account.flatMap { ($0.isDeleted || $0.managedObjectContext == nil) ? nil : $0 }
        }

        for (transaction, isIncoming, account) in [(outgoing, false, linkable(from)), (incoming, true, linkable(to))] {
            if transaction.id == nil {
                transaction.id = UUID()
            }

            transaction.transferID = transferID
            transaction.income = isIncoming
            transaction.account = account
            transaction.category = nil
            transaction.note = trimmedNote
            transaction.amount = amount
            transaction.currencyCode = currencyCode
            setDate(date, on: transaction)

            // Both legs carry the recurrence, and each logs its own side of every occurrence.
            // One logged by a repeat stays marked as such when it's edited later.
            if repeatType > 0 || transaction.recurringType > 0 { transaction.onceRecurring = repeatType > 0 }
            transaction.setRecurrence(type: repeatType, every: repeatCoefficient, end: repeatEnd)
        }

        // An edit that moves the payment, or changes how much or when, works its interest out again: the old
        // charge stayed in the debt it was first paid to, at the old amount. A payment that now goes to a debt for
        // the first time is logged with interest, as a new one is. An edit of only the note leaves it, even when
        // the person deleted the interest themselves.
        var logsInterest = leg == nil
        if leg != nil {
            let paymentChanged = previousPayment.map {
                $0.account != incoming.account || $0.amount != amount || $0.currencyCode != currencyCode || $0.date != incoming.date
            } ?? true

            if paymentChanged {
                if hadInterest {
                    deleteInterestCharges(forTransfer: transferID)
                }
                logsInterest = hadInterest || previousPayment?.account != incoming.account
            }
        }

        if logsInterest {
            logInterest(forPayment: incoming)
        }
        if repeatType > 0 {
            updateRecurringTransaction(transaction: incoming, inserted: inserted)
        }

        return (outgoing, incoming)
    }

    /// Turns one leg of a transfer back into an ordinary transaction in its own account, deleting the other leg.
    func endTransfer(keeping leg: Transaction) {
        if let counterpart = leg.transferCounterpart {
            container.viewContext.delete(counterpart)
        }

        deleteInterestCharges(forTransfer: leg.transferID)
        leg.transferID = nil
    }

    /// Logs a balance adjustment of `difference` in `account`, or saves an edit of one: positive raises the balance,
    /// negative lowers it. It's in `currencyCode`, the account's own currency, and never repeats.
    /// See `BalanceAdjustmentPredicate` for how it stays out of spending and income.
    @discardableResult
    func saveBalanceAdjustment(editing adjustment: Transaction? = nil, in account: AccountChoice, difference: Double, currencyCode: String, date: Date, note: String) -> Transaction {
        let transaction = adjustment ?? Transaction(context: container.viewContext)

        if transaction.id == nil {
            transaction.id = UUID()
        }

        transaction.transferID = transaction.id
        transaction.income = difference > 0
        transaction.amount = abs(difference)
        transaction.currencyCode = currencyCode.uppercased()
        // An account deleted meanwhile, such as by sync, can't be linked; what was in it is in Main now.
        transaction.account = account.account.flatMap { ($0.isDeleted || $0.managedObjectContext == nil) ? nil : $0 }
        transaction.category = nil
        transaction.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        setDate(date, on: transaction)
        transaction.clearRecurrence()
        transaction.recurringCoefficient = 1
        transaction.onceRecurring = false

        save()
        return transaction
    }

    /// Sets a transaction's date and the day and month it's grouped under.
    func setDate(_ date: Date, on transaction: Transaction) {
        let calendar = Calendar(identifier: .gregorian)

        transaction.date = date
        transaction.day = calendar.date(bySettingHour: 0, minute: 0, second: 0, of: date) ?? Date.now
        transaction.month = calendar.date(from: calendar.dateComponents([.month, .year], from: date)) ?? Date.now
    }

    // fetching

    /// Transactions that still repeat. Recurring transfers are only logged, never counted as charges, so they're
    /// left out unless `includingTransfers`.
    func fetchRequestForRecurringTransactions(includingTransfers: Bool = false) -> NSFetchRequest<Transaction> {
        let itemRequest: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        let recurring = NSPredicate(format: "%K > %i", #keyPath(Transaction.recurringType), 0)
        itemRequest.predicate = includingTransfers ? recurring : TransferPredicate.excluding(recurring)
        return itemRequest
    }

    /// Both legs of each transfer; a list shows each once with `oneLegPerTransfer()`.
    func fetchRequestForRecentTransactions(type: TimePeriod) -> NSFetchRequest<Transaction> {
        let itemRequest: NSFetchRequest<Transaction> = Transaction.fetchRequest()

        var calendar = Calendar(identifier: .gregorian)

        calendar.firstWeekday = UserDefaults(suiteName: "group.com.rafaelsoh.dime")!.integer(forKey: "firstWeekday")
        calendar.minimumDaysInFirstWeek = 4

        switch type {
        case .unknown:
            return itemRequest
        case .day:
            let today = calendar.startOfDay(for: Date.now)
            let nextDay = calendar.date(byAdding: .day, value: 1, to: today)!

            let startPredicate = NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), today as CVarArg)
            let endPredicate = NSPredicate(format: "%K < %@", #keyPath(Transaction.date), nextDay as CVarArg)

            let andPredicate = NSCompoundPredicate(type: .and, subpredicates: [startPredicate, endPredicate])

            itemRequest.predicate = andPredicate
            itemRequest.sortDescriptors = [
                NSSortDescriptor(keyPath: \Transaction.date, ascending: false)
            ]

            return itemRequest
        case .week:
            let dateComponents = calendar.dateComponents([.weekOfYear, .yearForWeekOfYear], from: Date.now)

            let thisWeek = calendar.date(from: dateComponents)!
            let nextWeek = calendar.date(byAdding: .day, value: 7, to: thisWeek)!

            let startPredicate = NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), thisWeek as CVarArg)
            let endPredicate = NSPredicate(format: "%K < %@", #keyPath(Transaction.date), nextWeek as CVarArg)

            let andPredicate = NSCompoundPredicate(type: .and, subpredicates: [startPredicate, endPredicate])

            itemRequest.predicate = andPredicate
            itemRequest.sortDescriptors = [
                NSSortDescriptor(keyPath: \Transaction.date, ascending: false)
            ]

            return itemRequest
        case .month:
            // The user's month, which may start on another day than the 1st.
            let thisMonth = getStartOfMonth(startDay: monthStartDaySetting())
            let nextMonth = monthPeriodStart(after: thisMonth)

            let startPredicate = NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), thisMonth as CVarArg)
            let endPredicate = NSPredicate(format: "%K < %@", #keyPath(Transaction.date), nextMonth as CVarArg)

            let andPredicate = NSCompoundPredicate(type: .and, subpredicates: [startPredicate, endPredicate])

            itemRequest.predicate = andPredicate
            itemRequest.sortDescriptors = [
                NSSortDescriptor(keyPath: \Transaction.date, ascending: false)
            ]

            return itemRequest
        case .year:
            let dateComponents = calendar.dateComponents([.year], from: Date.now)

            let thisYear = calendar.date(from: dateComponents)!
            let nextYear = calendar.date(byAdding: .year, value: 1, to: thisYear)!

            let startPredicate = NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), thisYear as CVarArg)
            let endPredicate = NSPredicate(format: "%K < %@", #keyPath(Transaction.date), nextYear as CVarArg)

            let andPredicate = NSCompoundPredicate(type: .and, subpredicates: [startPredicate, endPredicate])

            itemRequest.predicate = andPredicate
            itemRequest.sortDescriptors = [
                NSSortDescriptor(keyPath: \Transaction.date, ascending: false)
            ]

            return itemRequest
        }
    }

    func fetchRequestForExport() -> NSFetchRequest<Transaction> {
        let itemRequest: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        itemRequest.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        return itemRequest
    }

    func fetchRequestForCategoriesMigration(income: Bool? = nil) -> NSFetchRequest<Category> {
        let itemRequest: NSFetchRequest<Category> = Category.fetchRequest()
        itemRequest.sortDescriptors = [NSSortDescriptor(key: "dateCreated", ascending: true)]

        if let unwrappedIncome = income {
            itemRequest.predicate = NSPredicate(format: "income = %d", unwrappedIncome)
            return itemRequest
        } else {
            return itemRequest
        }
    }

    func fetchRequestForCategories(income: Bool) -> NSFetchRequest<Category> {
        let itemRequest: NSFetchRequest<Category> = Category.fetchRequest()
        itemRequest.sortDescriptors = [NSSortDescriptor(key: "order", ascending: true)]
        itemRequest.predicate = NSPredicate(format: "income = %d", income)
        return itemRequest
    }

    func getAllCategories(income: Bool) -> [Category] {
        let request: NSFetchRequest<Category> = Category.fetchRequest()
        request.sortDescriptors = [NSSortDescriptor(key: "order", ascending: true)]
        request.predicate = NSPredicate(format: "income = %d", income)

        return results(for: request)
    }

    func getSuggestedNotes(searchQuery: String, category: Category?, income: Bool) -> [Transaction] {
        let itemRequest: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        itemRequest.sortDescriptors = [NSSortDescriptor(keyPath: \Transaction.date, ascending: false)]

        let beginPredicate = NSPredicate(format: "%K BEGINSWITH[cd] %@", #keyPath(Transaction.note), searchQuery)
        let containPredicate = NSPredicate(format: "%K CONTAINS[cd] %@", #keyPath(Transaction.note), searchQuery)
        let compound = NSCompoundPredicate(orPredicateWithSubpredicates: [beginPredicate, containPredicate])

        let incomePredicate = NSPredicate(format: "income = %d", income)

        if let unwrappedCategory = category {
            let categoryPredicate = NSPredicate(format: "%K == %@", #keyPath(Transaction.category), unwrappedCategory)

            let andPredicate = NSCompoundPredicate(type: .and, subpredicates: [compound, categoryPredicate, incomePredicate, TransferPredicate.excluded])

            itemRequest.predicate = andPredicate
        } else {
            let andPredicate = NSCompoundPredicate(type: .and, subpredicates: [compound, incomePredicate, TransferPredicate.excluded])
            itemRequest.predicate = andPredicate
        }

        // Only a few suggestions fit above the keypad. Comparing every match with every kept note was
        // quadratic in the matches, and with thousands of transactions typing a note hung (DIME-IOS-12).
        itemRequest.fetchBatchSize = 50
        let transactions = results(for: itemRequest)

        var seenNotes = Set<String>()
        var suggestions: [Transaction] = []

        for transaction in transactions {
            // Its tags are for that time, such as a trip, so they're neither searched nor suggested.
            let note = transaction.noteWithoutTags
            guard !note.isEmpty, seenNotes.insert(note).inserted else {
                continue
            }
            if NoteTags.mayHaveTags(transaction.wrappedNote),
               note.range(of: searchQuery, options: [.caseInsensitive, .diacriticInsensitive]) == nil {
                continue
            }

            suggestions.append(transaction)

            if suggestions.count == Self.suggestedNoteLimit {
                break
            }
        }

        return suggestions
    }

    static let suggestedNoteLimit = 12

    @available(iOS 16, *)
    func findCategory(withId id: UUID) throws -> Category {
        let request: NSFetchRequest<Category> = Category.fetchRequest()
        request.fetchLimit = 1
        request.predicate = NSPredicate(format: "id = %@", id as CVarArg)

        let match: Category?
        do {
            match = try container.viewContext.fetch(request).first
        } catch {
            // Shortcuts show "not found" either way; only a failed read is reported.
            DataIntegrityLog.readFailed(error, entity: request.entityName, operation: "fetch")
            throw CustomError.notFound
        }

        guard let foundCategory = match else {
            throw CustomError.notFound
        }
        return foundCategory
    }

    func getAllBudgets() -> [Budget] {
        let request: NSFetchRequest<Budget> = Budget.fetchRequest()
        request.sortDescriptors = [NSSortDescriptor(key: "dateCreated", ascending: true)]
        return results(for: request)
    }

    @available(iOS 16, *)
    func findBudget(withId id: UUID) throws -> Budget {
        let request: NSFetchRequest<Budget> = Budget.fetchRequest()
        request.fetchLimit = 1
        request.predicate = NSPredicate(format: "id = %@", id as CVarArg)

        let match: Budget?
        do {
            match = try container.viewContext.fetch(request).first
        } catch {
            // Shortcuts show "not found" either way; only a failed read is reported.
            DataIntegrityLog.readFailed(error, entity: request.entityName, operation: "fetch")
            throw CustomError.notFound
        }

        guard let foundBudget = match else {
            throw CustomError.notFound
        }
        return foundBudget
    }

    func categoryCheck(name: String, emoji: String, income: Bool) -> (error: CategoryError, order: Int64) {
        if name.trimmingCharacters(in: .whitespacesAndNewlines) == "" && emoji == "" {
            return (CategoryError.incomplete, 0)
        } else if name.trimmingCharacters(in: .whitespacesAndNewlines) == "" {
            return (CategoryError.missingName, 0)
        } else if emoji == "" {
            return (CategoryError.missingEmoji, 0)
        }

        if income {
            let fetchRequest = fetchRequestForCategories(income: true)
            let incomeCategories = results(for: fetchRequest)

            var emojiArray = [String]()
            var nameArray = [String]()

            incomeCategories.forEach { category in
                emojiArray.append(category.wrappedEmoji)
                nameArray.append(category.wrappedName)
            }

            if emojiArray.contains(emoji) && nameArray.contains(name) {
                return (CategoryError.duplicate, 0)
            } else if emojiArray.contains(emoji) {
                return (CategoryError.duplicateEmoji, 0)
            } else if nameArray.contains(name) {
                return (CategoryError.duplicateName, 0)
            } else {
                let newItemOrder = (incomeCategories.last?.order ?? 0) + 1
                return (CategoryError.none, newItemOrder)
            }
        } else {
            let fetchRequest = fetchRequestForCategories(income: false)
            let expenseCategories = results(for: fetchRequest)

            var emojiArray = [String]()
            var nameArray = [String]()

            expenseCategories.forEach { category in
                emojiArray.append(category.wrappedEmoji)
                nameArray.append(category.wrappedName)
            }

            if emojiArray.contains(emoji) && nameArray.contains(name) {
                return (CategoryError.duplicate, 0)
            } else if emojiArray.contains(emoji) {
                return (CategoryError.duplicateEmoji, 0)
            } else if nameArray.contains(name) {
                return (CategoryError.duplicateName, 0)
            } else {
                let newItemOrder = (expenseCategories.last?.order ?? 0) + 1
                return (CategoryError.none, newItemOrder)
            }
        }
    }

    func categoryCheckEdit(name: String, emoji: String, toEdit: Category) -> (error: CategoryError, order: Int64) {
        if name.trimmingCharacters(in: .whitespacesAndNewlines) == "" && emoji == "" {
            return (CategoryError.incomplete, 0)
        } else if name.trimmingCharacters(in: .whitespacesAndNewlines) == "" {
            return (CategoryError.missingName, 0)
        } else if emoji == "" {
            return (CategoryError.missingEmoji, 0)
        }

        if toEdit.income {
            let fetchRequest = fetchRequestForCategories(income: true)
            var incomeCategories = results(for: fetchRequest)

            if let position = incomeCategories.firstIndex(of: toEdit) {
                incomeCategories.remove(at: position)
            }

            var emojiArray = [String]()
            var nameArray = [String]()

            incomeCategories.forEach { category in
                emojiArray.append(category.wrappedEmoji)
                nameArray.append(category.wrappedName)
            }

            if emojiArray.contains(emoji) && nameArray.contains(name) {
                return (CategoryError.duplicate, 0)
            } else if emojiArray.contains(emoji) {
                return (CategoryError.duplicateEmoji, 0)
            } else if nameArray.contains(name) {
                return (CategoryError.duplicateName, 0)
            } else {
                let newItemOrder = (incomeCategories.last?.order ?? 0) + 1
                return (CategoryError.none, newItemOrder)
            }
        } else {
            let fetchRequest = fetchRequestForCategories(income: false)
            var expenseCategories = results(for: fetchRequest)

            if let position = expenseCategories.firstIndex(of: toEdit) {
                expenseCategories.remove(at: position)
            }

            var emojiArray = [String]()
            var nameArray = [String]()

            expenseCategories.forEach { category in
                emojiArray.append(category.wrappedEmoji)
                nameArray.append(category.wrappedName)
            }

            if emojiArray.contains(emoji) && nameArray.contains(name) {
                return (CategoryError.duplicate, 0)
            } else if emojiArray.contains(emoji) {
                return (CategoryError.duplicateEmoji, 0)
            } else if nameArray.contains(name) {
                return (CategoryError.duplicateName, 0)
            } else {
                let newItemOrder = (expenseCategories.last?.order ?? 0) + 1
                return (CategoryError.none, newItemOrder)
            }
        }
    }

    func fetchRequestForBudgets() -> NSFetchRequest<Budget> {
        let itemRequest: NSFetchRequest<Budget> = Budget.fetchRequest()

        return itemRequest
    }

    func fetchRequestForMainBudget() -> NSFetchRequest<MainBudget> {
        let itemRequest: NSFetchRequest<MainBudget> = MainBudget.fetchRequest()

        return itemRequest
    }

    /// Totals for the log and Shortcuts. Transfers are neither spending nor income.
    func fetchRequestForLogView(type: Int, optionalIncome: Bool?, categoryFilters: [Category] = []) -> NSFetchRequest<Transaction> {
        let request = fetchRequestForLogViewIncludingTransfers(type: type, optionalIncome: optionalIncome, categoryFilters: categoryFilters)
        request.predicate = TransferPredicate.excluding(request.predicate)
        return request
    }

    private func fetchRequestForLogViewIncludingTransfers(type: Int, optionalIncome: Bool?, categoryFilters: [Category] = []) -> NSFetchRequest<Transaction> {
        let itemRequest: NSFetchRequest<Transaction> = Transaction.fetchRequest()

        var calendar = Calendar(identifier: .gregorian)

        calendar.firstWeekday = UserDefaults(suiteName: "group.com.rafaelsoh.dime")!.integer(forKey: "firstWeekday")
        calendar.minimumDaysInFirstWeek = 4

        let dateCapPredicate = NSPredicate(format: "%K <= %@", #keyPath(Transaction.date), Date.now as CVarArg)

        // all time
        if type == 5 {
            let andPredicate: NSCompoundPredicate
            let superPredicate: NSCompoundPredicate

            var categoryPredicates = [NSPredicate]()

            for category in categoryFilters {
                categoryPredicates.append(NSPredicate(format: "%K == %@", #keyPath(Transaction.category), category))
            }

            let categoryCompoundPredicate = NSCompoundPredicate(type: .or, subpredicates: categoryPredicates)

            if let income = optionalIncome {
                let incomePredicate = NSPredicate(format: "income = %d", income)

                andPredicate = NSCompoundPredicate(type: .and, subpredicates: [incomePredicate, dateCapPredicate])

                superPredicate = NSCompoundPredicate(type: .and, subpredicates: [andPredicate, categoryCompoundPredicate])
            } else {
                andPredicate = NSCompoundPredicate(type: .and, subpredicates: [dateCapPredicate])

                superPredicate = NSCompoundPredicate(type: .and, subpredicates: [andPredicate, categoryCompoundPredicate])
            }

            if categoryFilters.isEmpty {
                itemRequest.predicate = andPredicate
            } else {
                itemRequest.predicate = superPredicate
            }

            return itemRequest
        } else {
            let startPredicate: NSPredicate

            if type == 1 {
                let today = calendar.startOfDay(for: Date.now)
                startPredicate = NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), today as CVarArg)
            } else if type == 2 {
                let dateComponents = calendar.dateComponents([.weekOfYear, .yearForWeekOfYear], from: Date.now)
                let thisWeek = calendar.date(from: dateComponents)!
                startPredicate = NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), thisWeek as CVarArg)
            } else if type == 3 {
                let startOfMonth = UserDefaults(suiteName: "group.com.rafaelsoh.dime")!.integer(forKey: "firstDayOfMonth")

                let thisMonth = getStartOfMonth(startDay: startOfMonth)
                startPredicate = NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), thisMonth as CVarArg)
            } else {
                let dateComponents = calendar.dateComponents([.year], from: Date.now)
                let thisYear = calendar.date(from: dateComponents)!
                startPredicate = NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), thisYear as CVarArg)
            }

            let andPredicate: NSCompoundPredicate
            let superPredicate: NSCompoundPredicate

            var categoryPredicates = [NSPredicate]()

            for category in categoryFilters {
                categoryPredicates.append(NSPredicate(format: "%K == %@", #keyPath(Transaction.category), category))
            }

            let categoryCompoundPredicate = NSCompoundPredicate(type: .or, subpredicates: categoryPredicates)

            if let income = optionalIncome {
                let incomePredicate = NSPredicate(format: "income = %d", income)

                andPredicate = NSCompoundPredicate(type: .and, subpredicates: [startPredicate, incomePredicate, dateCapPredicate])

                superPredicate = NSCompoundPredicate(type: .and, subpredicates: [andPredicate, categoryCompoundPredicate])
            } else {
                andPredicate = NSCompoundPredicate(type: .and, subpredicates: [startPredicate, dateCapPredicate])

                superPredicate = NSCompoundPredicate(type: .and, subpredicates: [andPredicate, categoryCompoundPredicate])
            }

            if categoryFilters.isEmpty {
                itemRequest.predicate = andPredicate
            } else {
                itemRequest.predicate = superPredicate
            }

            return itemRequest
        }

    }

    var currencyConverter: CurrencyConverter {
        .current()
    }

    /// The main currency, without the exchange rates `currencyConverter` loads.
    var mainCurrency: String {
        CurrencyConverter.currentMainCurrency()
    }

    // In a shared store participants may have different main currencies, so a missing currency would be
    // ambiguous: every new transaction names its currency. Shortcuts, automations and imports nobody watches
    // use the account's currency, which is the main currency for Main; only the entry screen, where the currency
    // is on show, starts from the last used in an account in the main currency.
    func currencyForNewTransaction(in account: AccountChoice = .main) -> String {
        account.currency(mainCurrency: mainCurrency)
    }

    func currencyForNewEntry(in account: AccountChoice = .main) -> String {
        let main = mainCurrency
        return CurrencyPreferences.defaultCurrency(
            mainCurrency: main,
            recent: CurrencyPreferences.recentCurrencies(in: CurrencyConverter.appGroupDefaults),
            accountCurrency: account.currency(mainCurrency: main)
        )
    }

    /// Dates of transactions in a currency other than the main one, and of transactions in the main currency that
    /// are in an account with a currency of its own: the only days rates are needed for.
    func foreignCurrencyDates() -> [Date] {
        let main = mainCurrency
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = NSPredicate(format: "%K != nil AND NOT (%K ==[c] %@)", #keyPath(Transaction.currencyCode), #keyPath(Transaction.currencyCode), main)
        var dates = results(for: request).compactMap(\.date)

        let currencies = AccountCurrencies.load(in: container.viewContext, mainCurrency: main)
        guard !currencies.isEmpty else {
            return dates
        }

        // The account's balance converts them into its currency at their date's rate.
        let inAccounts: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        inAccounts.predicate = NSPredicate(format: "%K != nil AND (%K == nil OR %K ==[c] %@)", #keyPath(Transaction.account), #keyPath(Transaction.currencyCode), #keyPath(Transaction.currencyCode), main)
        inAccounts.relationshipKeyPathsForPrefetching = ["account"]
        for transaction in results(for: inAccounts) where currencies.foreignCurrency(of: AccountChoice(transaction.account).key) != nil {
            if let date = transaction.date {
                dates.append(date)
            }
        }

        return dates
    }

    /// Whether any account has a currency other than the main one, whose balance needs the latest rates even with
    /// nothing foreign logged in it.
    var hasForeignCurrencyAccounts: Bool {
        !AccountCurrencies.load(in: container.viewContext, mainCurrency: mainCurrency).isEmpty
    }

    /// For when the user picks a foreign currency, so its conversion can be previewed before anything is saved.
    func ensureLatestExchangeRates() {
        if ExchangeRateStore.shared.needsLatest(now: Date()) {
            refreshExchangeRates(force: true)
        }
    }

    // Only the app fetches rates; the widgets and intents read what it cached. Without foreign transactions or
    // accounts nothing is fetched unless `force` is set.
    func refreshExchangeRates(force: Bool = false, including extraDates: [Date] = []) {
        let dates = foreignCurrencyDates() + extraDates

        guard force || !dates.isEmpty || hasForeignCurrencyAccounts else {
            return
        }

        Task {
            let result = await ExchangeRateStore.shared.refresh(dates: dates, force: force)

            if result.addedDays > 0 {
                DispatchQueue.main.async {
                    self.updateRecurringTransactionsIfReady()
                    self.objectWillChange.send()
                    WidgetReloader.reloadAll()
                }
            }
        }
    }

    func getShortcutInsights(type: Int, timeframe: Int, optionalIncome: Bool?, categories: [Category]) -> Double {
        shortcutInsightsTotal(type: type, timeframe: timeframe, optionalIncome: optionalIncome, categories: categories).value
    }

    /// `accounts` limits it to some accounts; nil counts every account.
    func shortcutInsightsTotal(type: Int, timeframe: Int, optionalIncome: Bool?, categories: [Category], accounts: NSPredicate? = nil) -> MoneyTotal {
        let fetchRequest = fetchRequestForLogView(type: timeframe, optionalIncome: optionalIncome, categoryFilters: categories)
        if let accounts {
            fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [fetchRequest.predicate, accounts].compactMap { $0 })
        }
        let allTransactions = results(for: fetchRequest)

        return allTransactions.total(using: currencyConverter, signed: type == 1)
    }

    func getLogViewTotalSpent(type: Int) -> Double {
        logViewTotal(type: type, income: false).value
    }

    func getLogViewTotalIncome(type: Int) -> Double {
        logViewTotal(type: type, income: true).value
    }

    func logViewTotal(type: Int, income: Bool) -> MoneyTotal {
        let fetchRequest = fetchRequestForLogView(type: type, optionalIncome: income)
        let allTransactions = results(for: fetchRequest)

        return allTransactions.total(using: currencyConverter)
    }

    func getLogViewTotalNet(type: Int) -> (value: Double, positive: Bool) {
        let total = logViewNetTotal(type: type).value

        if total >= 0 {
            return (total, true)
        } else {
            return (abs(total), false)
        }
    }

    func logViewNetTotal(type: Int) -> MoneyTotal {
        let fetchRequest = fetchRequestForLogView(type: type, optionalIncome: nil)
        let allTransactions = results(for: fetchRequest)

        return allTransactions.total(using: currencyConverter, signed: true)
    }

    /// The log header's net, spent and earned totals from one fetch, and with `lineGraph` (the header's
    /// display type) its line graph. Call on `context`'s queue.
    func logInsightsSummary(type: Int, lineGraph displayType: Int?, in context: NSManagedObjectContext) -> LogInsightsSummary {
        let transactions = results(for: fetchRequestForLogView(type: type, optionalIncome: nil), in: context)
        let converter = currencyConverter
        var summary = LogInsightsSummary()

        summary.net = transactions.total(using: converter, signed: true)
        summary.spent = transactions.filter { !$0.income }.total(using: converter)
        summary.income = transactions.filter(\.income).total(using: converter)

        if let displayType {
            if displayType == 1 {
                summary.lineGraph = lineGraphNet(type: type, in: context).points
            } else {
                summary.lineGraph = lineGraph(income: displayType == 2, type: type, in: context).points
            }
        }

        return summary
    }

    /// `logInsightsSummary` worked out on a background context.
    ///
    /// The header used to fetch every transaction in its time frame several times over on each redraw, and
    /// the log redraws it on every change to the view context. While CloudKit merged an import into a store
    /// of 4,000 transactions, that held the main thread for 10 seconds (DIME-IOS-Q).
    func loadLogInsightsSummary(type: Int, lineGraph displayType: Int?) async -> LogInsightsSummary {
        await withCheckedContinuation { continuation in
            container.performBackgroundTask { context in
                continuation.resume(returning: self.logInsightsSummary(type: type, lineGraph: displayType, in: context))
            }
        }
    }

    /// Every account's balance, and how much each changed in the log's time frame `type`, for the log header's
    /// Balances mode.
    ///
    /// A balance is everything logged in the account up to now, transfers included: a transfer moves money from
    /// one balance to another, and its two legs cancel out in the total. Upcoming transactions aren't counted.
    ///
    /// Each account's balance and change are in its own currency, which `currencies` names for the accounts not in
    /// the main currency. The total is the net worth in the main currency, each account at the latest rate.
    func accountBalancesSummary(type: Int, in context: NSManagedObjectContext, using converter: CurrencyConverter? = nil, now: Date = .now) -> AccountBalancesSummary {
        let converter = converter ?? currencyConverter
        let currencies = AccountCurrencies.load(in: context, mainCurrency: converter.mainCurrency)
        var summary = AccountBalancesSummary()
        summary.currencies = currencies

        let everything: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        everything.predicate = NSPredicate(format: "%K <= %@", #keyPath(Transaction.date), now as NSDate)
        let transactions = results(for: everything, in: context)

        summary.total = transactions.heldTotal(using: converter, currencies: currencies, now: now)
        summary.balances = DataController.balancesByAccount(transactions, using: converter, currencies: currencies)

        // What a goal held, or a debt owed, before Dime knew of it, as its own page counts it.
        for (key, starting) in startingBalances(in: context) {
            summary.balances[key, default: MoneyTotal()].value += starting
            if let currency = currencies.foreignCurrency(of: key) {
                summary.total.value += converter.heldValue(starting, inAccountCurrency: currency, now: now, report: &summary.total.report)
            } else {
                summary.total.value += starting
            }
        }

        let cash = cashTotal(transactions, in: context, using: converter, currencies: currencies, now: now)
        summary.cash = cash.cash
        summary.hasGoalsOrDebts = cash.hasGoalsOrDebts

        let recent = results(for: fetchRequestForLogViewIncludingTransfers(type: type, optionalIncome: nil), in: context)

        summary.totalChange = recent.heldTotal(using: converter, currencies: currencies, now: now)
        summary.changes = DataController.balancesByAccount(recent, using: converter, currencies: currencies)

        return summary
    }

    /// What's in Main and the everyday accounts together, in the main currency: the net worth without goals and
    /// debts. Money put into a goal or paid towards a debt leaves it, where the net worth stays the same, which
    /// three people reported as the transfer not coming out of their account. Also whether there's any goal or
    /// debt, without which this is the net worth.
    func cashTotal(_ transactions: [Transaction], in context: NSManagedObjectContext, using converter: CurrencyConverter, currencies: AccountCurrencies, now: Date) -> (cash: MoneyTotal, hasGoalsOrDebts: Bool) {
        let request: NSFetchRequest<Account> = Account.fetchRequest()
        request.predicate = NSCompoundPredicate(notPredicateWithSubpredicate: AccountKind.everyday.predicate)
        let savingsKeys = Set(results(for: request, in: context).filter { !$0.isDeleted }.map(\.key))

        let everyday = transactions.filter { !savingsKeys.contains(AccountBalancesSummary.key(for: $0)) }
        var cash = everyday.heldTotal(using: converter, currencies: currencies, now: now)

        for (key, starting) in startingBalances(in: context) where !savingsKeys.contains(key) {
            if let currency = currencies.foreignCurrency(of: key) {
                cash.value += converter.heldValue(starting, inAccountCurrency: currency, now: now, report: &cash.report)
            } else {
                cash.value += starting
            }
        }
        return (cash, !savingsKeys.isEmpty)
    }

    /// What `transactions` add to each account they're in, by `AccountChoice.key`, each in its account's currency.
    static func balancesByAccount(_ transactions: [Transaction], using converter: CurrencyConverter, currencies: AccountCurrencies) -> [String: MoneyTotal] {
        let byAccount = Dictionary(grouping: transactions) { AccountBalancesSummary.key(for: $0) }
        var balances: [String: MoneyTotal] = [:]
        for (key, inAccount) in byAccount {
            let inCurrency = currencies.foreignCurrency(of: key).map { converter.converting(into: $0) } ?? converter
            balances[key] = inAccount.total(using: inCurrency, signed: true)
        }
        return balances
    }

    /// Each account's starting balance, keyed like `AccountBalancesSummary.balances`: what a goal already held or a
    /// debt owed when it was added, in the account's currency. Accounts without one are left out.
    func startingBalances(in context: NSManagedObjectContext) -> [String: Double] {
        let request: NSFetchRequest<Account> = Account.fetchRequest()
        request.predicate = NSPredicate(format: "startingBalance != 0")
        var balances: [String: Double] = [:]
        for account in results(for: request, in: context) where !account.isDeleted && abs(account.startingBalance) >= 0.005 {
            balances[AccountChoice.account(account).key, default: 0] += account.startingBalance
        }
        return balances
    }

    /// Every account's balance up to now, keyed like `AccountBalancesSummary.balances` and in each account's
    /// currency, worked out on a background context. The account picker shows these beside each account.
    func loadAccountBalances() async -> [String: MoneyTotal] {
        await withCheckedContinuation { continuation in
            container.performBackgroundTask { context in
                let converter = self.currencyConverter
                let currencies = AccountCurrencies.load(in: context, mainCurrency: converter.mainCurrency)
                let everything: NSFetchRequest<Transaction> = Transaction.fetchRequest()
                everything.predicate = NSPredicate(format: "%K <= %@", #keyPath(Transaction.date), Date.now as NSDate)
                everything.relationshipKeyPathsForPrefetching = ["account"]
                let transactions = self.results(for: everything, in: context)

                var balances = DataController.balancesByAccount(transactions, using: converter, currencies: currencies)
                for (key, starting) in self.startingBalances(in: context) {
                    balances[key, default: MoneyTotal()].value += starting
                }
                continuation.resume(returning: balances)
            }
        }
    }

    /// `accountBalancesSummary` worked out on a background context, like `loadLogInsightsSummary`.
    func loadAccountBalancesSummary(type: Int) async -> AccountBalancesSummary {
        await withCheckedContinuation { continuation in
            container.performBackgroundTask { context in
                continuation.resume(returning: self.accountBalancesSummary(type: type, in: context))
            }
        }
    }

    func getLineGraphDataNet(type: Int) -> [LineGraphDataPoint] {
        lineGraphNet(type: type).points
    }

    func lineGraphNet(type: Int, in context: NSManagedObjectContext? = nil) -> (points: [LineGraphDataPoint], report: ConversionReport) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date.now)

        let fetchRequest = fetchRequestForLineGraph(optionalIncome: nil)
        let transactions = results(for: fetchRequest, in: context)
        let converter = currencyConverter
        var report = ConversionReport()

        var holdingDataPoints = [LineGraphDataPoint]()
        var totalForDay = 0.0

        if type < 3 {
            let lastWeek = Calendar.current.date(byAdding: .day, value: -7, to: today)!
            var changingDate = Calendar.current.date(byAdding: .second, value: 86399, to: lastWeek)!

            for transaction in transactions {
                let amount = converter.amount(of: transaction.money, report: &report)

                if transaction.wrappedDate < changingDate {
                    if transaction.income {
                        totalForDay += amount
                    } else {
                        totalForDay -= amount
                    }
                } else {
                    let newData = LineGraphDataPoint(date: changingDate, amount: totalForDay)
                    holdingDataPoints.append(newData)
                    changingDate = Calendar.current.date(byAdding: .day, value: 1, to: changingDate)!

                    while transaction.wrappedDate > changingDate {
                        let anotherNewData = LineGraphDataPoint(date: changingDate, amount: totalForDay)
                        holdingDataPoints.append(anotherNewData)
                        changingDate = Calendar.current.date(byAdding: .day, value: 1, to: changingDate)!
                    }

                    if transaction.income {
                        totalForDay += amount
                    } else {
                        totalForDay -= amount
                    }
                }
            }

            let newData = LineGraphDataPoint(date: changingDate, amount: totalForDay)
            holdingDataPoints.append(newData)

            if changingDate < today {
                changingDate = Calendar.current.date(byAdding: .day, value: 1, to: changingDate)!

                while changingDate < today {
                    let anotherNewData = LineGraphDataPoint(date: changingDate, amount: totalForDay)
                    holdingDataPoints.append(anotherNewData)
                    changingDate = Calendar.current.date(byAdding: .day, value: 1, to: changingDate)!
                }

                let finalDate = LineGraphDataPoint(date: today, amount: totalForDay)
                holdingDataPoints.append(finalDate)
            }
        } else if type == 3 {
            let lastMonth = Calendar.current.date(byAdding: .month, value: -1, to: today)!
            var changingDate = Calendar.current.date(byAdding: .second, value: 86399, to: lastMonth)!

            for transaction in transactions {
                let amount = converter.amount(of: transaction.money, report: &report)

                if transaction.wrappedDate < changingDate {
                    if transaction.income {
                        totalForDay += amount
                    } else {
                        totalForDay -= amount
                    }
                } else {
                    let newData = LineGraphDataPoint(date: changingDate, amount: totalForDay)
                    holdingDataPoints.append(newData)
                    changingDate = Calendar.current.date(byAdding: .day, value: 1, to: changingDate)!

                    while transaction.wrappedDate > changingDate {
                        let anotherNewData = LineGraphDataPoint(date: changingDate, amount: totalForDay)
                        holdingDataPoints.append(anotherNewData)
                        changingDate = Calendar.current.date(byAdding: .day, value: 1, to: changingDate)!
                    }

                    if transaction.income {
                        totalForDay += amount
                    } else {
                        totalForDay -= amount
                    }
                }
            }

            let newData = LineGraphDataPoint(date: changingDate, amount: totalForDay)
            holdingDataPoints.append(newData)

            if changingDate < today {
                changingDate = Calendar.current.date(byAdding: .day, value: 1, to: changingDate)!

                while changingDate < today {
                    let anotherNewData = LineGraphDataPoint(date: changingDate, amount: totalForDay)
                    holdingDataPoints.append(anotherNewData)
                    changingDate = Calendar.current.date(byAdding: .day, value: 1, to: changingDate)!
                }

                let finalDate = LineGraphDataPoint(date: today, amount: totalForDay)
                holdingDataPoints.append(finalDate)
            }
        } else if type == 4 {
            let dateComponents = calendar.dateComponents([.month, .year], from: Date.now)
            let thisMonth = calendar.date(from: dateComponents)!
            let nextMonth = calendar.date(byAdding: .month, value: 1, to: thisMonth)!
            var changingDate = calendar.date(byAdding: .year, value: -1, to: nextMonth)!

            for transaction in transactions {
                let amount = converter.amount(of: transaction.money, report: &report)

                if transaction.wrappedDate < changingDate {
                    if transaction.income {
                        totalForDay += amount
                    } else {
                        totalForDay -= amount
                    }
                } else {
                    let dataDate = calendar.date(byAdding: .day, value: -1, to: changingDate)!
                    let newData = LineGraphDataPoint(date: dataDate, amount: totalForDay)
                    holdingDataPoints.append(newData)
                    changingDate = Calendar.current.date(byAdding: .month, value: 1, to: changingDate)!

                    while transaction.wrappedDate > changingDate {
                        let newDataDate = calendar.date(byAdding: .day, value: -1, to: changingDate)!
                        let anotherNewData = LineGraphDataPoint(date: newDataDate, amount: totalForDay)
                        holdingDataPoints.append(anotherNewData)
                        changingDate = Calendar.current.date(byAdding: .month, value: 1, to: changingDate)!
                    }

                    if transaction.income {
                        totalForDay += amount
                    } else {
                        totalForDay -= amount
                    }
                }
            }

            let dataDate = calendar.date(byAdding: .day, value: -1, to: changingDate)!
            let newData = LineGraphDataPoint(date: dataDate, amount: totalForDay)
            holdingDataPoints.append(newData)

            if changingDate < nextMonth {
                changingDate = Calendar.current.date(byAdding: .month, value: 1, to: changingDate)!

                while changingDate < nextMonth {
                    let anotherDataDate = calendar.date(byAdding: .day, value: -1, to: changingDate)!
                    let anotherNewData = LineGraphDataPoint(date: anotherDataDate, amount: totalForDay)
                    holdingDataPoints.append(anotherNewData)
                    changingDate = Calendar.current.date(byAdding: .month, value: 1, to: changingDate)!
                }

                let finalDate = LineGraphDataPoint(date: today, amount: totalForDay)
                holdingDataPoints.append(finalDate)
            }
        }

        return (holdingDataPoints, report)
    }

    func getLineGraphData(income: Bool, type: Int) -> [LineGraphDataPoint] {
        lineGraph(income: income, type: type).points
    }

    func lineGraph(income: Bool, type: Int, in context: NSManagedObjectContext? = nil) -> (points: [LineGraphDataPoint], report: ConversionReport) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date.now)

        let fetchRequest = fetchRequestForLineGraph(optionalIncome: income)
        let transactions = results(for: fetchRequest, in: context)
        let converter = currencyConverter
        var report = ConversionReport()

        var holdingDataPoints = [LineGraphDataPoint]()
        var totalForDay = 0.0

        if type < 3 {
            let lastWeek = Calendar.current.date(byAdding: .day, value: -7, to: today)!
            var changingDate = Calendar.current.date(byAdding: .second, value: 86399, to: lastWeek)!

            for transaction in transactions {
                if transaction.wrappedDate > lastWeek {
                    let amount = converter.amount(of: transaction.money, report: &report)

                    if transaction.wrappedDate < changingDate {
                        totalForDay += amount
                    } else {
                        let newData = LineGraphDataPoint(date: changingDate, amount: totalForDay)
                        holdingDataPoints.append(newData)
                        changingDate = Calendar.current.date(byAdding: .day, value: 1, to: changingDate)!
                        totalForDay = 0

                        while transaction.wrappedDate > changingDate {
                            let anotherNewData = LineGraphDataPoint(date: changingDate, amount: 0)
                            holdingDataPoints.append(anotherNewData)
                            changingDate = Calendar.current.date(byAdding: .day, value: 1, to: changingDate)!
                        }

                        totalForDay += amount
                    }
                }
            }

            let newData = LineGraphDataPoint(date: changingDate, amount: totalForDay)
            holdingDataPoints.append(newData)
            totalForDay = 0

            if changingDate < today {
                changingDate = Calendar.current.date(byAdding: .day, value: 1, to: changingDate)!

                while changingDate < today {
                    let anotherNewData = LineGraphDataPoint(date: changingDate, amount: 0)
                    holdingDataPoints.append(anotherNewData)
                    changingDate = Calendar.current.date(byAdding: .day, value: 1, to: changingDate)!
                }

                let finalDate = LineGraphDataPoint(date: today, amount: totalForDay)
                holdingDataPoints.append(finalDate)
            }
        } else if type == 3 {
            let lastMonth = Calendar.current.date(byAdding: .month, value: -1, to: today)!
            var changingDate = Calendar.current.date(byAdding: .second, value: 86399, to: lastMonth)!

            for transaction in transactions {
                if transaction.wrappedDate > lastMonth {
                    let amount = converter.amount(of: transaction.money, report: &report)

                    if transaction.wrappedDate < changingDate {
                        totalForDay += amount
                    } else {
                        let newData = LineGraphDataPoint(date: changingDate, amount: totalForDay)
                        holdingDataPoints.append(newData)
                        changingDate = Calendar.current.date(byAdding: .day, value: 1, to: changingDate)!
                        totalForDay = 0

                        while transaction.wrappedDate > changingDate {
                            let anotherNewData = LineGraphDataPoint(date: changingDate, amount: 0)
                            holdingDataPoints.append(anotherNewData)
                            changingDate = Calendar.current.date(byAdding: .day, value: 1, to: changingDate)!
                        }

                        totalForDay += amount
                    }
                }
            }

            let newData = LineGraphDataPoint(date: changingDate, amount: totalForDay)
            holdingDataPoints.append(newData)

            if changingDate < today {
                changingDate = Calendar.current.date(byAdding: .day, value: 1, to: changingDate)!

                while changingDate < today {
                    let anotherNewData = LineGraphDataPoint(date: changingDate, amount: 0)
                    holdingDataPoints.append(anotherNewData)
                    changingDate = Calendar.current.date(byAdding: .day, value: 1, to: changingDate)!
                }

                let finalDate = LineGraphDataPoint(date: today, amount: 0)
                holdingDataPoints.append(finalDate)
            }
        } else if type == 4 {
            let dateComponents = calendar.dateComponents([.month, .year], from: Date.now)
            let thisMonth = calendar.date(from: dateComponents)!
            let thisMonthLastYear = calendar.date(byAdding: .year, value: -1, to: thisMonth)!
            let nextMonth = calendar.date(byAdding: .month, value: 1, to: thisMonth)!
            var changingDate = calendar.date(byAdding: .year, value: -1, to: nextMonth)!

            for transaction in transactions {
                if transaction.wrappedDate > thisMonthLastYear {
                    let amount = converter.amount(of: transaction.money, report: &report)

                    if transaction.wrappedDate < changingDate {
                        totalForDay += amount
                    } else {
                        let dataDate = calendar.date(byAdding: .day, value: -1, to: changingDate)!
                        let newData = LineGraphDataPoint(date: dataDate, amount: totalForDay)
                        holdingDataPoints.append(newData)
                        changingDate = Calendar.current.date(byAdding: .month, value: 1, to: changingDate)!
                        totalForDay = 0

                        while transaction.wrappedDate > changingDate {
                            let newDataDate = calendar.date(byAdding: .day, value: -1, to: changingDate)!
                            let anotherNewData = LineGraphDataPoint(date: newDataDate, amount: 0)
                            holdingDataPoints.append(anotherNewData)
                            changingDate = Calendar.current.date(byAdding: .month, value: 1, to: changingDate)!
                        }

                        totalForDay += amount
                    }
                }
            }

            let dataDate = calendar.date(byAdding: .day, value: -1, to: changingDate)!
            let newData = LineGraphDataPoint(date: dataDate, amount: totalForDay)
            holdingDataPoints.append(newData)

            if changingDate < nextMonth {
                changingDate = Calendar.current.date(byAdding: .month, value: 1, to: changingDate)!

                while changingDate < nextMonth {
                    let anotherDataDate = calendar.date(byAdding: .day, value: -1, to: changingDate)!
                    let anotherNewData = LineGraphDataPoint(date: anotherDataDate, amount: 0)
                    holdingDataPoints.append(anotherNewData)
                    changingDate = Calendar.current.date(byAdding: .month, value: 1, to: changingDate)!
                }

                let finalDate = LineGraphDataPoint(date: today, amount: 0)
                holdingDataPoints.append(finalDate)
            }
        }

        return (holdingDataPoints, report)
    }

    func getBudgetLeftover(budget: Budget? = nil, overallBudget: MainBudget? = nil) -> Double {
        budgetLeftover(budget: budget, overallBudget: overallBudget).value
    }

    // Budgets are in the main currency; spending against them is converted to it.
    func budgetLeftover(budget: Budget? = nil, overallBudget: MainBudget? = nil) -> MoneyTotal {
        let itemRequest: NSFetchRequest<Transaction>
        let budgetAmount: Double

        if let unwrappedOverallBudget = overallBudget {
            itemRequest = fetchRequestForMainBudgetTransactions(budget: unwrappedOverallBudget)
            budgetAmount = unwrappedOverallBudget.amount
        } else if let unwrappedBudget = budget {
            itemRequest = fetchRequestForBudgetTransactions(budget: unwrappedBudget)
            budgetAmount = unwrappedBudget.amount
        } else {
            itemRequest = Transaction.fetchRequest()
            budgetAmount = 0
        }

        let transactions = results(for: itemRequest)

        var leftover = transactions.total(using: currencyConverter)
        leftover.value = budgetAmount - leftover.value

        let rolling: RolloverBudget? = overallBudget.map { $0 as RolloverBudget } ?? budget
        if let rolling, let carry = rolloverCarryIn(for: rolling, category: budget?.category, at: rolling.startDate ?? Date.now) {
            leftover.value += carry
        }

        return leftover
    }

    /// What rolls into the period starting at `start`, or nil when the budget doesn't roll over or the period starts before rollover did.
    func rolloverCarryIn(for budget: RolloverBudget, category: Category?, at start: Date) -> Double? {
        rolloverCarryIn(for: budget, scope: category.map(BudgetScope.category) ?? .overall, at: start)
    }

    func rolloverCarryIn(for budget: RolloverBudget, scope: BudgetScope, at start: Date) -> Double? {
        guard let rollover = BudgetRollover(budget), rollover.periods(until: start) != nil else { return nil }
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = BudgetRollover.spendingPredicate(rollover, before: start, scope: scope, accounts: budget.accountPredicate)
        let spent = results(for: request).total(using: currencyConverter).value
        return rollover.carryIn(at: start, spentSinceAnchor: spent)
    }

    func fetchRequestForMainBudgetTransactions(budget: MainBudget) -> NSFetchRequest<Transaction> {
        let itemRequest: NSFetchRequest<Transaction> = Transaction.fetchRequest()

        let startPredicate = NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), budget.startDate! as CVarArg)
        let endPredicate = NSPredicate(format: "%K <= %@", #keyPath(Transaction.date), Date.now as CVarArg)
        let incomePredicate = NSPredicate(format: "income = %d", false)

        let predicates = [startPredicate, endPredicate, incomePredicate, TransferPredicate.excluded] + [budget.accountPredicate]

        itemRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)

        return itemRequest
    }

    func fetchRequestForBudgetTransactions(budget: Budget) -> NSFetchRequest<Transaction> {
        let itemRequest: NSFetchRequest<Transaction> = Transaction.fetchRequest()

        let startPredicate = NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), budget.startDate! as CVarArg)
        let endPredicate = NSPredicate(format: "%K <= %@", #keyPath(Transaction.date), Date.now as CVarArg)
        let categoryPredicate = NSPredicate(format: "%K == %@", #keyPath(Transaction.category), budget.category!)
        let incomePredicate = NSPredicate(format: "income = %d", false)

        let predicates = [startPredicate, endPredicate, categoryPredicate, incomePredicate, TransferPredicate.excluded] + [budget.accountPredicate]

        itemRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)

        return itemRequest
    }

    /// Transfers are neither spending nor income.
    func fetchRequestForLineGraph(optionalIncome: Bool?) -> NSFetchRequest<Transaction> {
        let request = fetchRequestForLineGraphIncludingTransfers(optionalIncome: optionalIncome)
        request.predicate = TransferPredicate.excluding(request.predicate)
        return request
    }

    private func fetchRequestForLineGraphIncludingTransfers(optionalIncome: Bool?) -> NSFetchRequest<Transaction> {
        let itemRequest: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        itemRequest.sortDescriptors = [NSSortDescriptor(keyPath: \Transaction.date, ascending: true)]

        if let income = optionalIncome {
            itemRequest.predicate = NSPredicate(format: "income = %d", income)
            return itemRequest
        } else {
            return itemRequest
        }
    }

    func fetchRequestForLogViewCategoryFilter(income: Bool) -> NSFetchRequest<Transaction> {
        let itemRequest: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        itemRequest.predicate = TransferPredicate.excluding(NSPredicate(format: "income = %d", income))
        return itemRequest
    }

    func getInsights(type: Int, date: Date, income: Bool, accounts: NSPredicate? = nil) -> (amount: Double, maximum: Double, average: Double, numberOfDays: Int, dates: [Date], dateDictionary: [Date: Double], report: ConversionReport) {
        let currentItemRequest: NSFetchRequest<Transaction> = fetchRequestForInsights(type: type, date: date, income: income, accounts: accounts)
        let currentTransactions = results(for: currentItemRequest)
        let converter = currencyConverter
        var report = ConversionReport()

        var iterativeDate = date

        if type == 1 {
            // tracking dates
            var dates = [Date]()
            var nextDate = date

            // calendar initialization
            var calendar = Calendar(identifier: .gregorian)

            calendar.firstWeekday = UserDefaults(suiteName: "group.com.rafaelsoh.dime")!.integer(forKey: "firstWeekday")
            calendar.minimumDaysInFirstWeek = 4

            var dictionary = [Date: Double]()
            var totalForWeek = 0.0
            var maximum = 0.0
            var numberOfDays = 0
            var weekAverage = 0.0

            for _ in 1 ... 7 {
                nextDate = calendar.date(byAdding: .day, value: 1, to: iterativeDate)!

                let holding = currentTransactions.filter {
                    $0.wrappedDate >= iterativeDate && $0.wrappedDate < nextDate
                }

                let holdingTotal = holding.total(using: converter)
                let total = holdingTotal.value
                report.merge(holdingTotal.report)

                totalForWeek += total

                dictionary[iterativeDate] = total

                if total > maximum {
                    maximum = total
                }

                if total != 0 {
                    numberOfDays += 1
                }

                dates.append(iterativeDate)
                iterativeDate = nextDate
            }

            let dateComponents = calendar.dateComponents([.weekOfYear, .yearForWeekOfYear], from: Date.now)

            let currentWeek = calendar.date(from: dateComponents)!

            if currentWeek == date {
//                let fromDate = Calendar.current.startOfDay(for: currentWeek)
//                let toDate = Calendar.current.startOfDay(for: Date.now)
                let numberOfDays = Calendar.current.dateComponents([.day], from: currentWeek, to: Date.now)

                weekAverage = totalForWeek / Double((numberOfDays.day! + 1))
            } else {
                weekAverage = totalForWeek / 7
            }

            return (totalForWeek, maximum, weekAverage, numberOfDays, dates, dictionary, report)
        } else if type == 2 {
            // tracking dates
            var dates = [Date]()
            var nextDate = date

            let calendar = Calendar(identifier: .gregorian)
            // A period starting on the 31st of January runs to 27 February: its own days, not January's.
            let periodEnd = monthPeriodStart(after: date)
            let range = 0 ..< max(1, Calendar.current.dateComponents([.day], from: date, to: periodEnd).day ?? 1)

            var dictionary = [Date: Double]()
            var totalForMonth = 0.0
            var maximum = 0.0
            var numberOfDays = 0
            var monthAverage = 0.0

            for _ in 1 ... range.count {
                nextDate = calendar.date(byAdding: .day, value: 1, to: iterativeDate)!

                let holding = currentTransactions.filter {
                    $0.wrappedDate >= iterativeDate && $0.wrappedDate < nextDate
                }

                let holdingTotal = holding.total(using: converter)
                let total = holdingTotal.value
                report.merge(holdingTotal.report)

                totalForMonth += total

                dictionary[iterativeDate] = total

                if total > maximum {
                    maximum = total
                }

                if total != 0 {
                    numberOfDays += 1
                }

                dates.append(iterativeDate)
                iterativeDate = nextDate
            }

            let next = monthPeriodStart(after: date)

            if next > Date.now {
                let numDays = Calendar.current.dateComponents([.day], from: date, to: Date.now)

                monthAverage = totalForMonth / Double((numDays.day! + 1))
            } else {
                monthAverage = totalForMonth / Double(range.count)
            }

            return (totalForMonth, maximum, monthAverage, numberOfDays, dates, dictionary, report)
        } else if type == 3 {
            // trackin dates
            var dates = [Date]()
            var nextDate = date

            let calendar = Calendar(identifier: .gregorian)

            var dictionary = [Date: Double]()
            var totalForYear = 0.0
            var maximum = 0.0
            var numberOfDays = 0
            var monthAverage = 0.0

            // Each bar is one of the user's months, not a calendar month, so a month starting on the last day
            // adds up the same here as in the month view.
            let starts = yearMonthBarStarts(year: date)
            let yearEnd = calendar.date(byAdding: .year, value: 1, to: date)!

            for index in starts.indices {
                iterativeDate = starts[index]
                nextDate = index + 1 < starts.count ? starts[index + 1] : yearEnd

                let holding = currentTransactions.filter {
                    $0.wrappedDate >= iterativeDate && $0.wrappedDate < nextDate
                }

                let holdingTotal = holding.total(using: converter)
                let total = holdingTotal.value
                report.merge(holdingTotal.report)

                totalForYear += total

                dictionary[iterativeDate] = total

                if total > maximum {
                    maximum = total
                }

                if total != 0 {
                    numberOfDays += 1
                }

                dates.append(iterativeDate)
                iterativeDate = nextDate
            }

            let dateComponents = calendar.dateComponents([.year], from: Date.now)

            let currentYear = calendar.date(from: dateComponents)!

            if currentYear == date {
                let months = (yearMonthBarIndex(of: Date.now, in: starts) ?? 11) + 1

                monthAverage = totalForYear / Double(months)
            } else {
                monthAverage = totalForYear / 12
            }

            return (totalForYear, maximum, monthAverage, numberOfDays, dates, dictionary, report)
        } else {
            return (0, 0, 0, 0, [Date](), [Date: Double](), report)
        }
    }

    /// Transfers are neither spending nor income. `accounts` limits it to some accounts.
    func fetchRequestForInsights(type: Int, date: Date, income: Bool? = nil, accounts: NSPredicate? = nil) -> NSFetchRequest<Transaction> {
        let itemRequest: NSFetchRequest<Transaction> = Transaction.fetchRequest()

        var calendar = Calendar(identifier: .gregorian)

        calendar.firstWeekday = UserDefaults(suiteName: "group.com.rafaelsoh.dime")!.integer(forKey: "firstWeekday")
        calendar.minimumDaysInFirstWeek = 4

        let startPredicate = NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), date as CVarArg)

        let endPredicate: NSPredicate

        if type == 1 {
            if calendar.isDate(date, equalTo: Date.now, toGranularity: .weekOfYear) {
                endPredicate = NSPredicate(format: "%K < %@", #keyPath(Transaction.date), Date.now as CVarArg)
            } else {
                let next = calendar.date(byAdding: .day, value: 7, to: date) ?? Date.now
                endPredicate = NSPredicate(format: "%K < %@", #keyPath(Transaction.date), next as CVarArg)
            }
        } else if type == 2 {
            let next = monthPeriodStart(after: date)

//            let endOfPeriod = calendar.date(byAdding: .day, value: -1, to: next) ?? Date.now
//
            if next > Date.now {
                endPredicate = NSPredicate(format: "%K < %@", #keyPath(Transaction.date), Date.now as CVarArg)
            } else {
                endPredicate = NSPredicate(format: "%K < %@", #keyPath(Transaction.date), next as CVarArg)
            }
//
//            if calendar.isDate(date, equalTo: Date.now, toGranularity: .month) {
//                endPredicate = NSPredicate(format: "%K < %@", #keyPath(Transaction.date), Date.now as CVarArg)
//            } else {
//
//                endPredicate = NSPredicate(format: "%K < %@", #keyPath(Transaction.date), next as CVarArg)
//            }
        } else {
            if calendar.isDate(date, equalTo: Date.now, toGranularity: .year) {
                endPredicate = NSPredicate(format: "%K < %@", #keyPath(Transaction.date), Date.now as CVarArg)
            } else {
                let next = calendar.date(byAdding: .year, value: 1, to: date) ?? Date.now
                endPredicate = NSPredicate(format: "%K < %@", #keyPath(Transaction.date), next as CVarArg)
            }
        }

        let andPredicate: NSCompoundPredicate

        if let unwrappedIncome = income {
            let incomePredicate = NSPredicate(format: "income = %d", unwrappedIncome)

            andPredicate = NSCompoundPredicate(type: .and, subpredicates: [startPredicate, incomePredicate, endPredicate, TransferPredicate.excluded] + [accounts].compactMap { $0 })
        } else {
            andPredicate = NSCompoundPredicate(type: .and, subpredicates: [startPredicate, endPredicate, TransferPredicate.excluded] + [accounts].compactMap { $0 })
        }

        itemRequest.predicate = andPredicate

        return itemRequest
    }

    func getInsightsSummary(type: Int, date: Date) -> (spent: Double, income: Double, net: Double, positive: Bool, average: Double) {
        let itemRequest: NSFetchRequest<Transaction> = fetchRequestForInsights(type: type, date: date)
        let currentTransactions = results(for: itemRequest)
        let converter = currencyConverter

        let holdingSpent = currentTransactions.filter { !$0.income }.total(using: converter).value
        let holdingIncome = currentTransactions.filter(\.income).total(using: converter).value

        let net = holdingIncome - holdingSpent
        let absoluteNet: Double
        let positive: Bool

        if net < 0 {
            absoluteNet = abs(net)
            positive = false
        } else {
            absoluteNet = net
            positive = true
        }

        let calendar = Calendar.current

        if type == 1 {
            if calendar.isDate(date, equalTo: Date.now, toGranularity: .weekOfYear) {
                let numberOfDays = Calendar.current.dateComponents([.day], from: date, to: Date.now)

                return (holdingSpent, holdingIncome, absoluteNet, positive, abs(net) / Double(numberOfDays.day! + 1))
            } else {
                return (holdingSpent, holdingIncome, absoluteNet, positive, abs(net) / 7)
            }
        } else if type == 2 {
            let next = monthPeriodStart(after: date)

            if next > Date.now {
                let numDays = Calendar.current.dateComponents([.day], from: date, to: Date.now)

                return (holdingSpent, holdingIncome, absoluteNet, positive, abs(net) / Double(numDays.day! + 1))
            } else {
                let numDays = Calendar.current.dateComponents([.day], from: date, to: next)

                return (holdingSpent, holdingIncome, absoluteNet, positive, abs(net) / Double(numDays.day! + 1))
            }
//            if calendar.isDate(date, equalTo: Date.now, toGranularity: .month) {
//                let numDays = Calendar.current.dateComponents([.day], from: date, to: Date.now)
//
//                return (holdingSpent, holdingIncome, absoluteNet, positive, abs(net) / Double(numDays.day! + 1))
//            } else {
//
//                let range = calendar.range(of: .day, in: .month, for: date)!
//                let numDays = range.count
//
//                return (holdingSpent, holdingIncome, absoluteNet, positive, abs(net) / Double(numDays))
//            }
        } else {
            if calendar.isDate(date, equalTo: Date.now, toGranularity: .year) {
                let numDays = Calendar.current.dateComponents([.month], from: date, to: Date.now)

                return (holdingSpent, holdingIncome, absoluteNet, positive, abs(net) / Double(numDays.month! + 1))
            } else {
                return (holdingSpent, holdingIncome, absoluteNet, positive, abs(net) / 12)
            }
        }
    }

    func fetchRequestForWidgetInsights(type: InsightsTimePeriod, income: Bool) -> (fetchRequest: NSFetchRequest<Transaction>, date: Date) {
        let itemRequest: NSFetchRequest<Transaction> = Transaction.fetchRequest()

        var calendar = Calendar(identifier: .gregorian)

        calendar.firstWeekday = UserDefaults(suiteName: "group.com.rafaelsoh.dime")!.integer(forKey: "firstWeekday")
        calendar.minimumDaysInFirstWeek = 4

        let endPredicate = NSPredicate(format: "%K < %@", #keyPath(Transaction.date), Date.now as CVarArg)

        let incomePredicate = NSPredicate(format: "income = %d", income)

        let startDate: Date
        let startPredicate: NSPredicate

        switch type {
        case .unknown:
            startDate = Date.now
            startPredicate = NSPredicate(format: "%K < %@", #keyPath(Transaction.date), Date.now as CVarArg)
        case .week:
            let dateComponents = calendar.dateComponents([.weekOfYear, .yearForWeekOfYear], from: Date.now)

            startDate = calendar.date(from: dateComponents)!

            startPredicate = NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), startDate as CVarArg)
        case .month:
            let startOfMonth = UserDefaults(suiteName: "group.com.rafaelsoh.dime")!.integer(forKey: "firstDayOfMonth")

            startDate = getStartOfMonth(startDay: startOfMonth)

            startPredicate = NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), startDate as CVarArg)
        case .year:
            let dateComponents = calendar.dateComponents([.year], from: Date.now)

            startDate = calendar.date(from: dateComponents)!

            startPredicate = NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), startDate as CVarArg)
        }

        let andPredicate = NSCompoundPredicate(type: .and, subpredicates: [startPredicate, endPredicate, incomePredicate, TransferPredicate.excluded])

        itemRequest.predicate = andPredicate
        itemRequest.sortDescriptors = [
            NSSortDescriptor(keyPath: \Transaction.date, ascending: false)
        ]

        return (itemRequest, startDate)
    }

    /// Both legs of each transfer, so twice `count` rows: a list shows each transfer once with
    /// `oneLegPerTransfer()`, then takes `count`.
    func fetchRequestForRecentTransactionsWithCount(type: TimePeriod, count: Int) -> NSFetchRequest<Transaction> {
        let request = fetchRequestForRecentTransactionsWithCountIncludingTransfers(type: type, count: count)
        // The widgets show spending: a balance adjustment only corrects a balance.
        request.predicate = BalanceAdjustmentPredicate.excluding(request.predicate)
        if request.fetchLimit > 0 {
            request.fetchLimit = count * 2
        }
        return request
    }

    private func fetchRequestForRecentTransactionsWithCountIncludingTransfers(type: TimePeriod, count: Int) -> NSFetchRequest<Transaction> {
        let itemRequest: NSFetchRequest<Transaction> = Transaction.fetchRequest()

        var calendar = Calendar(identifier: .gregorian)

        calendar.firstWeekday = UserDefaults(suiteName: "group.com.rafaelsoh.dime")!.integer(forKey: "firstWeekday")
        calendar.minimumDaysInFirstWeek = 4

        switch type {
        case .unknown:
            return itemRequest
        case .day:
            let today = calendar.startOfDay(for: Date.now)

            let startPredicate = NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), today as CVarArg)
            let endPredicate = NSPredicate(format: "%K < %@", #keyPath(Transaction.date), Date.now as CVarArg)

            let andPredicate = NSCompoundPredicate(type: .and, subpredicates: [startPredicate, endPredicate])

            itemRequest.predicate = andPredicate
            itemRequest.sortDescriptors = [
                NSSortDescriptor(keyPath: \Transaction.date, ascending: false)
            ]
            itemRequest.fetchLimit = count

            return itemRequest
        case .week:
            let dateComponents = calendar.dateComponents([.weekOfYear, .yearForWeekOfYear], from: Date.now)

            let thisWeek = calendar.date(from: dateComponents)!

            let startPredicate = NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), thisWeek as CVarArg)
            let endPredicate = NSPredicate(format: "%K < %@", #keyPath(Transaction.date), Date.now as CVarArg)

            let andPredicate = NSCompoundPredicate(type: .and, subpredicates: [startPredicate, endPredicate])

            itemRequest.predicate = andPredicate
            itemRequest.sortDescriptors = [
                NSSortDescriptor(keyPath: \Transaction.date, ascending: false)
            ]
            itemRequest.fetchLimit = count

            return itemRequest
        case .month:
            // The user's month, which may start on another day than the 1st.
            let thisMonth = getStartOfMonth(startDay: monthStartDaySetting())

            let startPredicate = NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), thisMonth as CVarArg)
            let endPredicate = NSPredicate(format: "%K < %@", #keyPath(Transaction.date), Date.now as CVarArg)

            let andPredicate = NSCompoundPredicate(type: .and, subpredicates: [startPredicate, endPredicate])

            itemRequest.predicate = andPredicate
            itemRequest.sortDescriptors = [
                NSSortDescriptor(keyPath: \Transaction.date, ascending: false)
            ]
            itemRequest.fetchLimit = count

            return itemRequest
        case .year:
            let dateComponents = calendar.dateComponents([.year], from: Date.now)

            let thisYear = calendar.date(from: dateComponents)!

            let startPredicate = NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), thisYear as CVarArg)
            let endPredicate = NSPredicate(format: "%K < %@", #keyPath(Transaction.date), Date.now as CVarArg)

            let andPredicate = NSCompoundPredicate(type: .and, subpredicates: [startPredicate, endPredicate])

            itemRequest.predicate = andPredicate
            itemRequest.sortDescriptors = [
                NSSortDescriptor(keyPath: \Transaction.date, ascending: false)
            ]
            itemRequest.fetchLimit = count

            return itemRequest
        }
    }

    func fetchRequestForMainBudgetWidget() -> (found: Bool, totalSpent: Double, budgetAmount: Double, percentage: Double, type: Int, startDate: Date) {
        let holding = results(for: fetchRequestForMainBudget())

        if let budget = holding.first {
            let itemRequest = fetchRequestForMainBudgetTransactions(budget: budget)
//
            let transactions = results(for: itemRequest)

            let holdingTotal = transactions.total(using: currencyConverter).value

            let percentageOfDays: Double

            let calendar = Calendar.current

            if budget.type == 1 {
                let components = calendar.dateComponents([.minute], from: budget.startDate!, to: Date.now)
                percentageOfDays = Double(components.minute!) / 1440
            } else {
                let components1 = calendar.dateComponents([.day], from: budget.startDate!, to: budget.endDate)
                let numberOfDays = components1.day!

                let components2 = calendar.dateComponents([.day], from: budget.startDate!, to: Date.now)
                let numberOfDaysPast = components2.day!

                percentageOfDays = Double(numberOfDaysPast) / Double(numberOfDays)
            }

            return (true, holdingTotal, budget.amount, percentageOfDays, Int(budget.type), budget.startDate!)

        } else {
            return (false, 0, 0, 0, 0, Date.now)
        }
    }

    /// For the interface. Integrity checks use `readableTransactionCount()`, which doesn't turn a failure into 0.
    func transactionCount() -> Int {
        readableTransactionCount() ?? 0
    }

    /// Nil when the count fails, as it does with the store out of the coordinator.
    func readableTransactionCount() -> Int? {
        count(of: "Transaction")
    }

    /// Only the counts that could be read. A missing key means the count failed, never that it was 0.
    func integrityCounts() -> [String: Int] {
        let names = [
            "Transaction": "transactions",
            "Category": "categories",
            "Budget": "budgets",
            "MainBudget": "mainBudgets",
            "TemplateTransaction": "templates",
            "Account": "accounts",
            "CategoryGroup": "categoryGroups",
            "GroupBudget": "groupBudgets",
            "GroupMembership": "groupMemberships"
        ]

        var counts: [String: Int] = [:]
        for (entityName, key) in names {
            counts[key] = count(of: entityName)
        }
        return counts
    }

    private func count(of entityName: String) -> Int? {
        guard container.managedObjectModel.entitiesByName[entityName] != nil else {
            return 0
        }

        let request = NSFetchRequest<NSManagedObject>(entityName: entityName)
        return container.viewContext.countReportingFailure(for: request)
    }

    private struct StoreFileFacts {
        var exists = false
        var bytes = 0
        var walBytes = 0
        var shmBytes = 0
        var snapshotCount = 0
    }

    private static func storeFileFacts(_ storeURL: URL?) -> StoreFileFacts {
        guard let storeURL else {
            return StoreFileFacts()
        }

        func byteCount(_ url: URL) -> Int {
            (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        }

        var facts = StoreFileFacts()
        facts.exists = FileManager.default.fileExists(atPath: storeURL.path)
        facts.bytes = byteCount(storeURL)
        facts.walBytes = byteCount(URL(fileURLWithPath: storeURL.path + "-wal"))
        facts.shmBytes = byteCount(URL(fileURLWithPath: storeURL.path + "-shm"))
        facts.snapshotCount = StoreSnapshot.list(in: StoreSnapshot.directory(forStoreAt: storeURL)).count
        return facts
    }

    private static func bulkDeletionOccurred(from start: Date?, to end: Date?) -> Bool {
        guard let deletion = UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.object(forKey: lastBulkDeletionKey) as? Date else {
            return false
        }
        if let start, deletion < start {
            return false
        }
        if let end, deletion > end.addingTimeInterval(2) {
            return false
        }
        return true
    }

    private static func cloudKitEventToken(_ type: NSPersistentCloudKitContainer.EventType) -> String {
        switch type {
        case .setup:
            return "setup"
        case .import:
            return "import"
        case .export:
            return "export"
        @unknown default:
            return "unknown"
        }
    }

    private static func accountStatusToken(_ status: CKAccountStatus) -> String {
        switch status {
        case .available:
            return "available"
        case .noAccount:
            return "noAccount"
        case .restricted:
            return "restricted"
        case .couldNotDetermine:
            return "couldNotDetermine"
        case .temporarilyUnavailable:
            return "temporarilyUnavailable"
        @unknown default:
            return "unknown"
        }
    }

    private func noteStoreLoaded(storeURL: URL?, migrationNeeded: Bool, countsBeforeMigration: [String: Int]?) {
        let facts = Self.storeFileFacts(storeURL)
        let counts = integrityCounts()
        var numbers = counts
        numbers["fileBytes"] = facts.bytes
        numbers["walBytes"] = facts.walBytes
        numbers["shmBytes"] = facts.shmBytes
        numbers["snapshotCount"] = facts.snapshotCount

        if let countsBeforeMigration {
            for (key, value) in countsBeforeMigration {
                numbers["before_\(key)"] = value
            }
        }

        // A count that couldn't be read is left out rather than compared as 0.
        let tracked = ["transactions", "categories", "budgets", "mainBudgets", "templates", "accounts"]
        let migrationDropped = migrationNeeded && countsBeforeMigration.map { before in
            tracked.contains { key in
                guard let now = counts[key], let earlier = before[key] else {
                    return false
                }
                return now < earlier
            }
        } ?? false
        let erasedAll = UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.bool(forKey: Self.didEraseAllDataKey) ?? false

        // Emptied: there were transactions at the previous load, more than the person has deleted since, and
        // now there are none. A new install's empty store (about 112 KB with CloudKit's tables) used to trip a
        // file-size check instead (DIME-IOS-1).
        let defaults = UserDefaults(suiteName: "group.com.rafaelsoh.dime")
        // 2.1.3 kept no count, so the first launch after updating from it compares with the count read from the
        // old file before it was migrated.
        let storedTransactionsAtLastLoad = defaults?.object(forKey: Self.transactionsAtLastLoadKey) as? Int
        let transactionsAtLastLoad = storedTransactionsAtLastLoad ?? countsBeforeMigration?["transactions"]
        let deletedSinceLastLoad = defaults?.integer(forKey: Self.deletedSinceLastLoadKey) ?? 0
        let erasedSinceLastLoad = defaults?.bool(forKey: Self.erasedSinceLastLoadKey) ?? false
        // What went that the person didn't delete here. When they deleted most of it themselves, the few left over
        // are far likelier their own deletes on another device, or rows an import removed, than a wipe: an iPad that
        // had 160 at its last load, 159 deleted by hand since, and none now was reported as emptied, and as missing
        // with no backup (DIME-IOS-8A and 8B on 3.2.2). A wipe takes everything, so at least half must be unexplained.
        let unexplained = (transactionsAtLastLoad ?? 0) - deletedSinceLastLoad
        let emptyWithoutErase = counts["transactions"] == 0
            && !erasedSinceLastLoad
            && unexplained > 0
            && unexplained * 2 >= (transactionsAtLastLoad ?? 0)
        numbers["transactionsAtLastLoad"] = transactionsAtLastLoad
        numbers["deletedSinceLastLoad"] = deletedSinceLastLoad
        let firstLoadWithCount = storedTransactionsAtLastLoad == nil

        if let transactions = counts["transactions"] {
            defaults?.set(transactions, forKey: Self.transactionsAtLastLoadKey)
            defaults?.set(0, forKey: Self.deletedSinceLastLoadKey)
            defaults?.set(false, forKey: Self.erasedSinceLastLoadKey)
        }

        DataIntegrityLog.breadcrumb(
            "store loaded",
            numbers: numbers,
            flags: [
                "migrationNeeded": migrationNeeded,
                "cloudKit": isCloudKitSyncEnabled,
                "fileExists": facts.exists,
                "syncPreferred": Self.isICloudSyncPreferred,
                "erasedAll": erasedAll,
                "erasedSinceLastLoad": erasedSinceLastLoad,
                "countsReadable": counts["transactions"] != nil,
                "firstLoadWithCount": firstLoadWithCount
            ],
            persist: migrationDropped || emptyWithoutErase || firstLoadWithCount
        )

        if migrationDropped {
            DataIntegrityLog.capture(
                "Store migration reduced record counts",
                numbers: numbers,
                flags: ["cloudKit": isCloudKitSyncEnabled]
            )
        }

        if emptyWithoutErase {
            DataIntegrityLog.captureOnce(
                key: "emptied-store",
                message: "Store emptied unexpectedly",
                numbers: numbers,
                flags: ["cloudKit": isCloudKitSyncEnabled, "migrationNeeded": migrationNeeded, "erasedAll": erasedAll, "firstLoadWithCount": firstLoadWithCount]
            )
        }

        if let now = counts["transactions"], let before = transactionsAtLastLoad, migrationDropped || emptyWithoutErase {
            reportLoss(before: before, after: now, source: emptyWithoutErase ? "emptied" : "migration")
        }
    }

    /// Records a drop in transactions that nothing done on this device explains, and asks the backups to offer
    /// what they have. Main thread.
    private func reportLoss(before: Int, after: Int, source: String) {
        detectedLoss = DetectedLoss(before: before, after: after, source: source)
        NotificationCenter.default.post(name: Self.transactionsDroppedNotification, object: self)
    }

    /// The person has seen what was found missing.
    func acknowledgeDetectedLoss() {
        detectedLoss = nil
    }

    // Main thread only.
    private var isCheckingForDrop = false
    /// A category's transactions are deleted by its cascade rule, which the delete count at save can miss, so any
    /// bulk delete since launch rules a drop out.
    private let launchedAt = Date()

    /// A store that isn't mirrored has nothing else watching it after it opens. Compares the transactions now with the
    /// count at this launch's load, less what the person deleted since; half gone, with at least 10 before, is a loss.
    private func checkForUnexpectedDrop(trigger: String) {
        guard reportsIntegrity, !isAppExtension, !isCloudKitSyncEnabled, !isCheckingForDrop, detectedLoss == nil, isStoreLoaded else {
            return
        }

        let defaults = UserDefaults(suiteName: "group.com.rafaelsoh.dime")
        guard let atLoad = defaults?.object(forKey: Self.transactionsAtLastLoadKey) as? Int, atLoad >= 10 else {
            return
        }

        isCheckingForDrop = true

        countTransactionsInBackground { [weak self] count in
            guard let self else {
                return
            }

            self.isCheckingForDrop = false

            // Read after the count, so a delete made meanwhile is included.
            let deleted = defaults?.integer(forKey: Self.deletedSinceLastLoadKey) ?? 0

            guard let count, (count + deleted) * 2 < atLoad, !Self.bulkDeletionOccurred(from: self.launchedAt, to: nil) else {
                return
            }

            DataIntegrityLog.capture(
                "Transactions dropped in a store that isn't synced",
                numbers: ["transactionsAtLoad": atLoad, "transactions": count, "deletedSinceLoad": deleted],
                flags: ["erasedAll": defaults?.bool(forKey: Self.didEraseAllDataKey) ?? false],
                tokens: ["trigger": trigger]
            )
            self.reportLoss(before: atLoad, after: count, source: "local")
        }
    }

    /// Fetches in the view context, or in `context` (on its queue) when given. A failure is reported to Sentry under
    /// the caller's name (`file` and `function`), since the screen it feeds would otherwise just look empty.
    func results<T: NSManagedObject>(
        for fetchRequest: NSFetchRequest<T>,
        in context: NSManagedObjectContext? = nil,
        file: String = #fileID,
        function: String = #function
    ) -> [T] {
        (context ?? container.viewContext).fetchReportingFailure(fetchRequest, file: file, function: function)
    }
}

extension Transaction {
    /// Every transaction as a fault, without its values: for views that only check whether there are any.
    static var identifiersOnlyRequest: NSFetchRequest<Transaction> {
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.sortDescriptors = []
        request.includesPropertyValues = false
        return request
    }
}

extension NSManagedObjectContext {
    private static let recordEntityNames: Set<String> = ["Transaction", "Category", "Budget", "MainBudget", "TemplateTransaction", "Account", "CategoryGroup", "GroupBudget", "GroupMembership"]

    /// A save in any context that changed Dime's records, delivered on the main queue.
    ///
    /// NSManagedObjectContextDidSave is posted on the saving context's queue: CloudKit imports and exports,
    /// backups and currency changes all save on background queues. A view's onReceive runs on that queue,
    /// and updating view state there crashed in MainActor.assumeIsolated. The objects are inspected before
    /// the hop, on the queue they belong to, and CloudKit's metadata-only saves are left out.
    static let recordsDidSave = NotificationCenter.default.publisher(for: .NSManagedObjectContextDidSave)
        .filter { notification in
            guard let userInfo = notification.userInfo else {
                return false
            }

            return [NSInsertedObjectsKey, NSUpdatedObjectsKey, NSDeletedObjectsKey].contains { key in
                guard let objects = userInfo[key] as? Set<NSManagedObject> else {
                    return false
                }

                return objects.contains { NSManagedObjectContext.recordEntityNames.contains($0.entity.name ?? "") }
            }
        }
        .map { _ in () }
        .receive(on: DispatchQueue.main)
        .share()
}

extension NSManagedObject {
    /// Deleted, here or by a change synced from another device, so it can't be changed, linked or deleted.
    var isGone: Bool {
        isDeleted || managedObjectContext == nil
    }
}

struct LogInsightsSummary: Equatable {
    var net = MoneyTotal()
    var spent = MoneyTotal()
    var income = MoneyTotal()
    var lineGraph: [LineGraphDataPoint] = []
}

/// What the log header shows in Balances mode. Accounts are keyed by `AccountChoice.key`; an account with
/// nothing logged has no entry, and its balance is zero.
struct AccountBalancesSummary: Equatable {
    /// Every account together: the net worth, in the main currency.
    var total = MoneyTotal()
    /// How much `total` changed in the time frame.
    var totalChange = MoneyTotal()
    /// Main and the everyday accounts together, in the main currency: `total` without goals and debts.
    var cash = MoneyTotal()
    /// Whether there's a goal or a debt, without which `cash` is `total`.
    var hasGoalsOrDebts = false
    /// Each in its account's currency.
    var balances: [String: MoneyTotal] = [:]
    var changes: [String: MoneyTotal] = [:]
    /// The accounts not in the main currency, and theirs.
    var currencies = AccountCurrencies()

    func balance(of choice: AccountChoice) -> MoneyTotal {
        balances[choice.key] ?? MoneyTotal()
    }

    func change(of choice: AccountChoice) -> MoneyTotal {
        changes[choice.key] ?? MoneyTotal()
    }

    /// The account a transaction counts towards. A transaction with no account, including one whose account
    /// was deleted, is in Main.
    static func key(for transaction: Transaction) -> String {
        AccountChoice(transaction.account).key
    }
}

struct LineGraphDataPoint: Equatable {
    let date: Date
    let amount: Double

    var dateString: String {
        CachedFormatter.date(template: "dMMM").string(from: date)
    }

    var monthString: String {
        CachedFormatter.date(format: "MMM yy").string(from: date)
    }

    var amountString: String {
        if abs(amount) < 1000 {
            return String(format: "%.2f", amount)
        } else {
            return String(format: "%.0f", amount)
        }
    }
}

/// The start-of-month setting for months that start on their last day. A month too short for the day a setting asks
/// for starts on its last day, so 31 is the last day of every month.
let lastDayOfMonthStartDay = 31

/// The start-of-month setting: 1 to 28, or `lastDayOfMonthStartDay`. Anything else counts as the 1st.
func monthStartDaySetting() -> Int {
    let day = UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.integer(forKey: "firstDayOfMonth") ?? 1
    return (1 ... lastDayOfMonthStartDay).contains(day) ? day : 1
}

/// Day `startDay` of the month holding `date`, or that month's last day when it has fewer days.
func monthPeriodStart(inMonthOf date: Date, startDay: Int, calendar: Calendar = .current) -> Date {
    let first = calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? calendar.startOfDay(for: date)
    let length = calendar.range(of: .day, in: .month, for: first)?.count ?? 28
    let day = min(max(startDay, 1), length)
    return calendar.date(byAdding: .day, value: day - 1, to: first) ?? first
}

/// The start of the month period `months` after the one starting at `start`.
///
/// Adding a month to the start date isn't enough once a period can start on a day some months don't have: the
/// period after 28 Feb is 31 Mar under the last-day setting, not 28 Mar. A start on its month's last day keeps to the
/// later day `startDay` asks for; any other start keeps its own day.
func monthPeriodStart(after start: Date, months: Int = 1, startDay: Int = monthStartDaySetting(), calendar: Calendar = .current) -> Date {
    let day = calendar.component(.day, from: start)
    let length = calendar.range(of: .day, in: .month, for: start)?.count ?? 31
    let anchor = day == length ? max(day, startDay) : day
    let first = calendar.date(from: calendar.dateComponents([.year, .month], from: start)) ?? start
    let month = calendar.date(byAdding: .month, value: months, to: first) ?? first
    return monthPeriodStart(inMonthOf: month, startDay: anchor, calendar: calendar)
}

func getStartOfMonth(startDay: Int) -> Date {
    guard (1 ... lastDayOfMonthStartDay).contains(startDay) else {
        let calendar = Calendar.current
        return calendar.date(from: calendar.dateComponents([.month, .year], from: Date.now)) ?? Date.now
    }
    return calculateStartOfMonthPeriod(earliestDate: Date.now, startOfMonthDay: startDay)
}

/// The start of the month period holding `earliestDate`, for months starting on `startOfMonthDay`.
func calculateStartOfMonthPeriod(earliestDate: Date, startOfMonthDay: Int, calendar: Calendar = .current) -> Date {
    let start = monthPeriodStart(inMonthOf: earliestDate, startDay: startOfMonthDay, calendar: calendar)
    guard earliestDate < start else { return start }
    let first = calendar.date(from: calendar.dateComponents([.year, .month], from: start)) ?? start
    let lastMonth = calendar.date(byAdding: .month, value: -1, to: first) ?? first
    return monthPeriodStart(inMonthOf: lastMonth, startDay: startOfMonthDay, calendar: calendar)
}

/// The calendar month a month period is named after: the month most of it falls in. Periods starting on the 17th or
/// later are mostly in the next month, so under the last-day setting 31 Jan – 27 Feb is February.
func monthPeriodNamedMonth(start: Date, startDay: Int = monthStartDaySetting(), calendar: Calendar = .current) -> Date {
    let first = calendar.date(from: calendar.dateComponents([.year, .month], from: start)) ?? start
    guard startDay >= 17 else { return first }
    return calendar.date(byAdding: .month, value: 1, to: first) ?? first
}

/// Where each of a calendar year's twelve monthly bars starts, under the start of month: each bar is the month
/// period named after its calendar month. The first bar starts on 1 January and the last runs to 31 December, so a
/// year still adds up to its own days; under the last-day setting the bars run 1–30 Jan, 31 Jan – 27 Feb, and so on
/// to 30 Nov – 31 Dec. Starting on the 1st gives the calendar months.
func yearMonthBarStarts(year date: Date, startDay: Int = monthStartDaySetting(), calendar: Calendar = .current) -> [Date] {
    let first = calendar.date(from: calendar.dateComponents([.year], from: date)) ?? date
    return (0 ..< 12).map { index in
        guard index > 0 else { return first }
        // The period named after a month starts in the month before when it starts late.
        let month = calendar.date(byAdding: .month, value: startDay >= 17 ? index - 1 : index, to: first) ?? first
        return monthPeriodStart(inMonthOf: month, startDay: startDay, calendar: calendar)
    }
}

/// Whether a monthly budget starting on `start` starts on the last day of each month. Budgets store only the start of
/// their current period, and the days they can otherwise start on stop at the 28th, so a start on a later last day is
/// one. On 28 February it could be the 28th too, and follows the start of month setting.
func monthlyBudgetStartsOnLastDay(_ start: Date, calendar: Calendar = .current) -> Bool {
    let day = calendar.component(.day, from: start)
    let length = calendar.range(of: .day, in: .month, for: start)?.count ?? 31
    return day == length && (day > 28 || monthStartDaySetting() == lastDayOfMonthStartDay)
}

/// The start of the monthly budget period `months` after the one starting at `start`, at the same time of day. It
/// keeps the start's day, as adding months does, except that a budget starting on the last day of the month keeps
/// to each month's last day: 28 Feb, 31 Mar, 30 Apr, rather than 28 Mar after February.
func monthlyBudgetStart(after start: Date, months: Int = 1, calendar: Calendar = .current) -> Date {
    let day = monthlyBudgetStartsOnLastDay(start, calendar: calendar) ? lastDayOfMonthStartDay : calendar.component(.day, from: start)
    let first = calendar.date(from: calendar.dateComponents([.year, .month], from: start)) ?? start
    let month = calendar.date(byAdding: .month, value: months, to: first) ?? first
    let date = monthPeriodStart(inMonthOf: month, startDay: day, calendar: calendar)
    let time = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: start)
    return calendar.date(byAdding: time, to: date) ?? date
}

/// Which of a year's monthly bars, from `yearMonthBarStarts`, holds `date`; nil outside the year.
func yearMonthBarIndex(of date: Date, in starts: [Date], calendar: Calendar = .current) -> Int? {
    guard let first = starts.first, date >= first,
          date < (calendar.date(byAdding: .year, value: 1, to: first) ?? first) else { return nil }
    return starts.lastIndex { $0 <= date }
}

#if DEBUG
// Launch with `-demoData minimal` or `-demoData varied` to run against a seeded in-memory store, or
// `-demoData empty` against an empty one, as on a new install.
enum DemoDataset: String {
    case minimal
    case varied
    case empty

    init?(arguments: [String]) {
        guard let index = arguments.firstIndex(of: "-demoData"), index + 1 < arguments.count else {
            return nil
        }

        self.init(rawValue: arguments[index + 1])
    }
}

/// Demo data in the app's language. `-demoCurrency JPY` also makes that the main currency, with amounts
/// scaled so they look natural in it, for localized App Store screenshots.
enum DemoLocale {
    static let currencyCode: String? = {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-demoCurrency"), index + 1 < arguments.count else { return nil }
        return arguments[index + 1].uppercased()
    }()

    /// Roughly how many units of the currency buy a dollar, and the steps amounts and budgets are rounded to.
    private static let scaling: (factor: Double, amountStep: Double, budgetStep: Double) = {
        switch currencyCode {
        case "BRL": return (5, 0.1, 50)
        case "CNY": return (7, 0.1, 50)
        case "TWD": return (30, 1, 100)
        case "TRY": return (40, 1, 500)
        case "RUB": return (90, 1, 1000)
        case "JPY": return (150, 10, 1000)
        case "KRW": return (1400, 100, 10000)
        case "GBP": return (0.8, 0.05, 10)
        case "AUD": return (1.5, 0.05, 10)
        case "CAD": return (1.35, 0.05, 10)
        case "INR": return (80, 1, 500)
        case "PKR": return (280, 10, 5000)
        case "BDT": return (110, 5, 1000)
        case "IDR": return (15500, 500, 100_000)
        case "VND": return (25000, 1000, 500_000)
        case "THB": return (35, 1, 500)
        case "MYR": return (4.5, 0.1, 50)
        case "UAH": return (40, 1, 500)
        case "SAR": return (3.75, 0.5, 50)
        case "ILS": return (3.7, 0.5, 50)
        case "CZK": return (23, 1, 500)
        case "DKK": return (7, 0.5, 100)
        case "NOK": return (10, 1, 100)
        case "SEK": return (10, 1, 100)
        case "PLN": return (4, 0.5, 50)
        case "HUF": return (360, 10, 5000)
        case "RON": return (4.5, 0.5, 50)
        default: return (1, 0.01, 10)
        }
    }()

    static var budgetStep: Double { scaling.budgetStep }

    static func amount(_ dollars: Double) -> Double {
        guard scaling.factor != 1 else { return dollars }
        return (dollars * scaling.factor / scaling.amountStep).rounded() * scaling.amountStep
    }

    static func text(_ english: String) -> String {
        guard let language = Bundle.main.preferredLocalizations.first else { return english }
        return translations[language]?[english] ?? moreTranslations[language]?[english] ?? english
    }

    // US-only shops become generic names outside English.
    private static let translations: [String: [String: String]] = [
        "de": [
            "Food": "Essen", "Groceries": "Lebensmittel", "Transport": "Verkehr", "Coffee": "Kaffee", "Shopping": "Shopping",
            "Entertainment": "Freizeit", "Bills": "Rechnungen", "Health": "Gesundheit", "Salary": "Gehalt", "Freelance": "Freiberuflich",
            "Blue Bottle": "Café", "Flat white": "Flat White", "Oat latte": "Hafer-Latte", "Cold brew": "Cold Brew",
            "Dinner – Ramen": "Abendessen – Ramen", "Thai with Mia": "Thai mit Mia", "Pizza night": "Pizzaabend", "Sushi": "Sushi",
            "Lunch": "Mittagessen", "Lunch with Sam": "Mittagessen mit Sam", "Poke bowl": "Poke Bowl", "Sandwich": "Sandwich",
            "Whole Foods": "Supermarkt", "Trader Joe's": "Wocheneinkauf", "Costco": "Großeinkauf", "Farmers market": "Wochenmarkt",
            "Metro card": "U-Bahn-Ticket", "Lyft": "Taxi", "Parking": "Parken", "New sneakers": "Neue Sneaker", "Desk lamp": "Schreibtischlampe",
            "Cinema": "Kino", "Concert tickets": "Konzertkarten", "Bowling": "Bowling", "Museum": "Museum",
            "Pharmacy": "Apotheke", "Dentist": "Zahnarzt", "Vitamins": "Vitamine", "Electricity": "Strom", "Phone plan": "Handyvertrag",
            "Logo design": "Logodesign", "Ramen": "Ramen", "Bakery": "Bäckerei",
        ],
        "es": [
            "Food": "Comida", "Groceries": "Súper", "Transport": "Transporte", "Coffee": "Café", "Shopping": "Compras",
            "Entertainment": "Ocio", "Bills": "Facturas", "Health": "Salud", "Salary": "Salario", "Freelance": "Freelance",
            "Blue Bottle": "Cafetería", "Flat white": "Flat white", "Oat latte": "Latte de avena", "Cold brew": "Cold brew",
            "Dinner – Ramen": "Cena – Ramen", "Thai with Mia": "Tailandés con Mia", "Pizza night": "Noche de pizza", "Sushi": "Sushi",
            "Lunch": "Almuerzo", "Lunch with Sam": "Almuerzo con Sam", "Poke bowl": "Poke", "Sandwich": "Sándwich",
            "Whole Foods": "Supermercado", "Trader Joe's": "Compra semanal", "Costco": "Compra grande", "Farmers market": "Mercado",
            "Metro card": "Metro", "Lyft": "Taxi", "Parking": "Aparcamiento", "New sneakers": "Zapatillas nuevas", "Desk lamp": "Lámpara de escritorio",
            "Cinema": "Cine", "Concert tickets": "Entradas de concierto", "Bowling": "Bolos", "Museum": "Museo",
            "Pharmacy": "Farmacia", "Dentist": "Dentista", "Vitamins": "Vitaminas", "Electricity": "Luz", "Phone plan": "Tarifa móvil",
            "Logo design": "Diseño de logo", "Ramen": "Ramen", "Bakery": "Panadería",
        ],
        "fr": [
            "Food": "Repas", "Groceries": "Courses", "Transport": "Transports", "Coffee": "Café", "Shopping": "Shopping",
            "Entertainment": "Loisirs", "Bills": "Factures", "Health": "Santé", "Salary": "Salaire", "Freelance": "Freelance",
            "Blue Bottle": "Café du coin", "Flat white": "Flat white", "Oat latte": "Latte avoine", "Cold brew": "Cold brew",
            "Dinner – Ramen": "Dîner – Ramen", "Thai with Mia": "Thaï avec Mia", "Pizza night": "Soirée pizza", "Sushi": "Sushis",
            "Lunch": "Déjeuner", "Lunch with Sam": "Déjeuner avec Sam", "Poke bowl": "Poke bowl", "Sandwich": "Sandwich",
            "Whole Foods": "Supermarché", "Trader Joe's": "Courses de la semaine", "Costco": "Grosses courses", "Farmers market": "Marché",
            "Metro card": "Ticket de métro", "Lyft": "Taxi", "Parking": "Parking", "New sneakers": "Nouvelles baskets", "Desk lamp": "Lampe de bureau",
            "Cinema": "Cinéma", "Concert tickets": "Billets de concert", "Bowling": "Bowling", "Museum": "Musée",
            "Pharmacy": "Pharmacie", "Dentist": "Dentiste", "Vitamins": "Vitamines", "Electricity": "Électricité", "Phone plan": "Forfait mobile",
            "Logo design": "Création de logo", "Ramen": "Ramen", "Bakery": "Boulangerie",
        ],
        "it": [
            "Food": "Pasti", "Groceries": "Spesa", "Transport": "Trasporti", "Coffee": "Caffè", "Shopping": "Shopping",
            "Entertainment": "Svago", "Bills": "Bollette", "Health": "Salute", "Salary": "Stipendio", "Freelance": "Freelance",
            "Blue Bottle": "Bar", "Flat white": "Flat white", "Oat latte": "Latte d’avena", "Cold brew": "Cold brew",
            "Dinner – Ramen": "Cena – Ramen", "Thai with Mia": "Thai con Mia", "Pizza night": "Serata pizza", "Sushi": "Sushi",
            "Lunch": "Pranzo", "Lunch with Sam": "Pranzo con Sam", "Poke bowl": "Poke", "Sandwich": "Panino",
            "Whole Foods": "Supermercato", "Trader Joe's": "Spesa settimanale", "Costco": "Spesa grossa", "Farmers market": "Mercato",
            "Metro card": "Biglietto metro", "Lyft": "Taxi", "Parking": "Parcheggio", "New sneakers": "Sneakers nuove", "Desk lamp": "Lampada da scrivania",
            "Cinema": "Cinema", "Concert tickets": "Biglietti concerto", "Bowling": "Bowling", "Museum": "Museo",
            "Pharmacy": "Farmacia", "Dentist": "Dentista", "Vitamins": "Vitamine", "Electricity": "Luce", "Phone plan": "Abbonamento telefono",
            "Logo design": "Design logo", "Ramen": "Ramen", "Bakery": "Panetteria",
        ],
        "ja": [
            "Food": "外食", "Groceries": "食料品", "Transport": "交通費", "Coffee": "コーヒー", "Shopping": "買い物",
            "Entertainment": "娯楽", "Bills": "固定費", "Health": "医療", "Salary": "給料", "Freelance": "副業",
            "Blue Bottle": "カフェ", "Flat white": "フラットホワイト", "Oat latte": "オーツラテ", "Cold brew": "コールドブリュー",
            "Dinner – Ramen": "夕食 – ラーメン", "Thai with Mia": "ミアとタイ料理", "Pizza night": "ピザパーティー", "Sushi": "寿司",
            "Lunch": "ランチ", "Lunch with Sam": "サムとランチ", "Poke bowl": "ポキ丼", "Sandwich": "サンドイッチ",
            "Whole Foods": "スーパー", "Trader Joe's": "週末の買い出し", "Costco": "まとめ買い", "Farmers market": "マルシェ",
            "Metro card": "地下鉄", "Lyft": "タクシー", "Parking": "駐車場", "New sneakers": "新しいスニーカー", "Desk lamp": "デスクライト",
            "Cinema": "映画", "Concert tickets": "コンサートチケット", "Bowling": "ボウリング", "Museum": "美術館",
            "Pharmacy": "薬局", "Dentist": "歯医者", "Vitamins": "サプリ", "Electricity": "電気代", "Phone plan": "携帯代",
            "Logo design": "ロゴデザイン", "Ramen": "ラーメン", "Bakery": "パン屋", "Uniqlo": "ユニクロ",
        ],
        "ko": [
            "Food": "식비", "Groceries": "장보기", "Transport": "교통", "Coffee": "커피", "Shopping": "쇼핑",
            "Entertainment": "여가", "Bills": "공과금", "Health": "건강", "Salary": "월급", "Freelance": "프리랜스",
            "Blue Bottle": "카페", "Flat white": "플랫 화이트", "Oat latte": "오트 라테", "Cold brew": "콜드브루",
            "Dinner – Ramen": "저녁 – 라멘", "Thai with Mia": "미아와 태국 음식", "Pizza night": "피자 파티", "Sushi": "초밥",
            "Lunch": "점심", "Lunch with Sam": "샘과 점심", "Poke bowl": "포케", "Sandwich": "샌드위치",
            "Whole Foods": "마트", "Trader Joe's": "주간 장보기", "Costco": "대용량 구매", "Farmers market": "시장",
            "Metro card": "지하철", "Lyft": "택시", "Parking": "주차", "New sneakers": "새 운동화", "Desk lamp": "책상 조명",
            "Cinema": "영화", "Concert tickets": "콘서트 티켓", "Bowling": "볼링", "Museum": "미술관",
            "Pharmacy": "약국", "Dentist": "치과", "Vitamins": "비타민", "Electricity": "전기 요금", "Phone plan": "휴대폰 요금",
            "Logo design": "로고 디자인", "Ramen": "라멘", "Bakery": "빵집", "Uniqlo": "유니클로", "Amazon": "온라인 쇼핑",
        ],
        "nl": [
            "Food": "Eten", "Groceries": "Boodschappen", "Transport": "Vervoer", "Coffee": "Koffie", "Shopping": "Winkelen",
            "Entertainment": "Uitjes", "Bills": "Rekeningen", "Health": "Gezondheid", "Salary": "Salaris", "Freelance": "Freelance",
            "Blue Bottle": "Koffiebar", "Flat white": "Flat white", "Oat latte": "Haverlatte", "Cold brew": "Cold brew",
            "Dinner – Ramen": "Diner – Ramen", "Thai with Mia": "Thais met Mia", "Pizza night": "Pizza-avond", "Sushi": "Sushi",
            "Lunch": "Lunch", "Lunch with Sam": "Lunch met Sam", "Poke bowl": "Poke bowl", "Sandwich": "Broodje",
            "Whole Foods": "Supermarkt", "Trader Joe's": "Weekboodschappen", "Costco": "Groothandel", "Farmers market": "Markt",
            "Metro card": "Metrokaartje", "Lyft": "Taxi", "Parking": "Parkeren", "New sneakers": "Nieuwe sneakers", "Desk lamp": "Bureaulamp",
            "Cinema": "Bioscoop", "Concert tickets": "Concertkaartjes", "Bowling": "Bowling", "Museum": "Museum",
            "Pharmacy": "Apotheek", "Dentist": "Tandarts", "Vitamins": "Vitamines", "Electricity": "Stroom", "Phone plan": "Telefoonabonnement",
            "Logo design": "Logo-ontwerp", "Ramen": "Ramen", "Bakery": "Bakker",
        ],
        "pt-BR": [
            "Food": "Comida", "Groceries": "Mercado", "Transport": "Transporte", "Coffee": "Café", "Shopping": "Compras",
            "Entertainment": "Lazer", "Bills": "Contas", "Health": "Saúde", "Salary": "Salário", "Freelance": "Freela",
            "Blue Bottle": "Cafeteria", "Flat white": "Flat white", "Oat latte": "Latte de aveia", "Cold brew": "Cold brew",
            "Dinner – Ramen": "Jantar – Lámen", "Thai with Mia": "Tailandês com a Mia", "Pizza night": "Noite da pizza", "Sushi": "Sushi",
            "Lunch": "Almoço", "Lunch with Sam": "Almoço com Sam", "Poke bowl": "Poke", "Sandwich": "Sanduíche",
            "Whole Foods": "Supermercado", "Trader Joe's": "Compras da semana", "Costco": "Compra do mês", "Farmers market": "Feira",
            "Metro card": "Metrô", "Lyft": "Táxi", "Parking": "Estacionamento", "New sneakers": "Tênis novo", "Desk lamp": "Luminária",
            "Cinema": "Cinema", "Concert tickets": "Ingressos do show", "Bowling": "Boliche", "Museum": "Museu",
            "Pharmacy": "Farmácia", "Dentist": "Dentista", "Vitamins": "Vitaminas", "Electricity": "Conta de luz", "Phone plan": "Plano de celular",
            "Logo design": "Design de logo", "Ramen": "Lámen", "Bakery": "Padaria",
        ],
        "ru": [
            "Food": "Еда", "Groceries": "Продукты", "Transport": "Транспорт", "Coffee": "Кофе", "Shopping": "Покупки",
            "Entertainment": "Развлечения", "Bills": "Счета", "Health": "Здоровье", "Salary": "Зарплата", "Freelance": "Фриланс",
            "Blue Bottle": "Кофейня", "Flat white": "Флэт уайт", "Oat latte": "Латте на овсяном", "Cold brew": "Колд брю",
            "Dinner – Ramen": "Ужин – рамен", "Thai with Mia": "Тайская кухня с Мией", "Pizza night": "Вечер пиццы", "Sushi": "Суши",
            "Lunch": "Обед", "Lunch with Sam": "Обед с Сэмом", "Poke bowl": "Поке", "Sandwich": "Сэндвич",
            "Whole Foods": "Супермаркет", "Trader Joe's": "Продукты на неделю", "Costco": "Закупка впрок", "Farmers market": "Рынок",
            "Metro card": "Метро", "Lyft": "Такси", "Parking": "Парковка", "New sneakers": "Новые кроссовки", "Desk lamp": "Настольная лампа",
            "Cinema": "Кино", "Concert tickets": "Билеты на концерт", "Bowling": "Боулинг", "Museum": "Музей",
            "Pharmacy": "Аптека", "Dentist": "Стоматолог", "Vitamins": "Витамины", "Electricity": "Электричество", "Phone plan": "Мобильная связь",
            "Logo design": "Дизайн логотипа", "Ramen": "Рамен", "Bakery": "Пекарня",
        ],
        "tr": [
            "Food": "Yemek", "Groceries": "Market", "Transport": "Ulaşım", "Coffee": "Kahve", "Shopping": "Alışveriş",
            "Entertainment": "Eğlence", "Bills": "Faturalar", "Health": "Sağlık", "Salary": "Maaş", "Freelance": "Serbest iş",
            "Blue Bottle": "Kafe", "Flat white": "Flat white", "Oat latte": "Yulaf sütlü latte", "Cold brew": "Cold brew",
            "Dinner – Ramen": "Akşam yemeği – Ramen", "Thai with Mia": "Mia ile Tayland yemeği", "Pizza night": "Pizza gecesi", "Sushi": "Suşi",
            "Lunch": "Öğle yemeği", "Lunch with Sam": "Sam ile öğle yemeği", "Poke bowl": "Poke", "Sandwich": "Sandviç",
            "Whole Foods": "Süpermarket", "Trader Joe's": "Haftalık alışveriş", "Costco": "Toplu alışveriş", "Farmers market": "Pazar",
            "Metro card": "Metro", "Lyft": "Taksi", "Parking": "Otopark", "New sneakers": "Yeni spor ayakkabı", "Desk lamp": "Masa lambası",
            "Cinema": "Sinema", "Concert tickets": "Konser bileti", "Bowling": "Bowling", "Museum": "Müze",
            "Pharmacy": "Eczane", "Dentist": "Diş hekimi", "Vitamins": "Vitamin", "Electricity": "Elektrik", "Phone plan": "Telefon faturası",
            "Logo design": "Logo tasarımı", "Ramen": "Ramen", "Bakery": "Fırın",
        ],
        "zh-Hans": [
            "Food": "餐饮", "Groceries": "买菜", "Transport": "交通", "Coffee": "咖啡", "Shopping": "购物",
            "Entertainment": "娱乐", "Bills": "账单", "Health": "医疗", "Salary": "工资", "Freelance": "副业",
            "Blue Bottle": "咖啡馆", "Flat white": "澳白", "Oat latte": "燕麦拿铁", "Cold brew": "冷萃",
            "Dinner – Ramen": "晚餐 – 拉面", "Thai with Mia": "和 Mia 吃泰餐", "Pizza night": "披萨之夜", "Sushi": "寿司",
            "Lunch": "午餐", "Lunch with Sam": "和 Sam 吃午饭", "Poke bowl": "波奇饭", "Sandwich": "三明治",
            "Whole Foods": "超市", "Trader Joe's": "每周采购", "Costco": "囤货", "Farmers market": "菜市场",
            "Uber": "网约车", "Metro card": "地铁", "Lyft": "打车", "Parking": "停车", "New sneakers": "新球鞋", "Uniqlo": "优衣库",
            "Amazon": "网购", "Desk lamp": "台灯", "Cinema": "电影", "Concert tickets": "演唱会门票", "Bowling": "保龄球", "Museum": "博物馆",
            "Pharmacy": "药店", "Dentist": "牙医", "Vitamins": "维生素", "Electricity": "电费", "Phone plan": "话费",
            "Logo design": "Logo 设计", "Netflix": "视频会员", "Ramen": "拉面", "Bakery": "面包店",
        ],
        "zh-Hant": [
            "Food": "餐飲", "Groceries": "買菜", "Transport": "交通", "Coffee": "咖啡", "Shopping": "購物",
            "Entertainment": "娛樂", "Bills": "帳單", "Health": "醫療", "Salary": "薪水", "Freelance": "接案",
            "Blue Bottle": "咖啡廳", "Flat white": "馥列白", "Oat latte": "燕麥拿鐵", "Cold brew": "冷萃",
            "Dinner – Ramen": "晚餐 – 拉麵", "Thai with Mia": "和 Mia 吃泰式料理", "Pizza night": "披薩之夜", "Sushi": "壽司",
            "Lunch": "午餐", "Lunch with Sam": "和 Sam 吃午餐", "Poke bowl": "波奇碗", "Sandwich": "三明治",
            "Whole Foods": "超市", "Trader Joe's": "每週採買", "Costco": "大量採購", "Farmers market": "傳統市場",
            "Metro card": "捷運", "Lyft": "計程車", "Parking": "停車", "New sneakers": "新球鞋", "Desk lamp": "檯燈",
            "Cinema": "電影", "Concert tickets": "演唱會門票", "Bowling": "保齡球", "Museum": "博物館",
            "Pharmacy": "藥局", "Dentist": "牙醫", "Vitamins": "維他命", "Electricity": "電費", "Phone plan": "電信費",
            "Logo design": "Logo 設計", "Ramen": "拉麵", "Bakery": "麵包店",
        ],
    ]

    // Added in 3.1.3: every other app language, and the accounts and transfer notes for the languages above.
    private static let moreTranslations: [String: [String: String]] = [
        "ar": [
            "Food": "طعام", "Groceries": "بقالة", "Transport": "مواصلات",
            "Coffee": "قهوة", "Shopping": "تسوق", "Entertainment": "ترفيه",
            "Bills": "فواتير", "Health": "صحة", "Salary": "راتب",
            "Freelance": "عمل حر", "Blue Bottle": "مقهى", "Flat white": "فلات وايت",
            "Oat latte": "لاتيه الشوفان", "Cold brew": "كولد برو", "Dinner – Ramen": "عشاء – رامن",
            "Thai with Mia": "تايلندي مع ميا", "Pizza night": "ليلة بيتزا", "Sushi": "سوشي",
            "Lunch": "غداء", "Lunch with Sam": "غداء مع سام", "Poke bowl": "بوكي",
            "Sandwich": "ساندويتش", "Whole Foods": "سوبرماركت", "Trader Joe's": "تسوق الأسبوع",
            "Costco": "تسوق بالجملة", "Farmers market": "سوق المزارعين", "Metro card": "بطاقة المترو",
            "Lyft": "تاكسي", "Parking": "موقف سيارات", "New sneakers": "حذاء رياضي جديد",
            "Desk lamp": "مصباح مكتب", "Cinema": "سينما", "Concert tickets": "تذاكر حفلة",
            "Bowling": "بولينغ", "Museum": "متحف", "Pharmacy": "صيدلية",
            "Dentist": "طبيب أسنان", "Vitamins": "فيتامينات", "Electricity": "كهرباء",
            "Phone plan": "باقة الجوال", "Logo design": "تصميم شعار", "Ramen": "رامن",
            "Bakery": "مخبز", "Dinner, split 3 ways": "عشاء مقسّم على ٣", "Card": "بطاقة",
            "Cash": "نقد", "Savings": "مدخرات", "ATM": "صراف آلي",
            "Checking": "حساب جارٍ", "Emergency Fund": "صندوق الطوارئ", "Travel": "السفر",
            "Investments": "استثمارات",
        ],
        "bn": [
            "Food": "খাবার", "Groceries": "মুদি", "Transport": "যাতায়াত",
            "Coffee": "কফি", "Shopping": "কেনাকাটা", "Entertainment": "বিনোদন",
            "Bills": "বিল", "Health": "স্বাস্থ্য", "Salary": "বেতন",
            "Freelance": "ফ্রিল্যান্স", "Blue Bottle": "ক্যাফে", "Flat white": "ফ্ল্যাট হোয়াইট",
            "Oat latte": "ওট ল্যাটে", "Cold brew": "কোল্ড ব্রু", "Dinner – Ramen": "রাতের খাবার – রামেন",
            "Thai with Mia": "মিয়ার সঙ্গে থাই", "Pizza night": "পিৎজা নাইট", "Sushi": "সুশি",
            "Lunch": "দুপুরের খাবার", "Lunch with Sam": "স্যামের সঙ্গে লাঞ্চ", "Poke bowl": "পোক বোল",
            "Sandwich": "স্যান্ডউইচ", "Whole Foods": "সুপারশপ", "Trader Joe's": "সাপ্তাহিক বাজার",
            "Costco": "পাইকারি বাজার", "Farmers market": "কৃষকের বাজার", "Metro card": "মেট্রো কার্ড",
            "Lyft": "ট্যাক্সি", "Parking": "পার্কিং", "New sneakers": "নতুন স্নিকার্স",
            "Desk lamp": "ডেস্ক ল্যাম্প", "Cinema": "সিনেমা", "Concert tickets": "কনসার্টের টিকিট",
            "Bowling": "বোলিং", "Museum": "জাদুঘর", "Pharmacy": "ফার্মেসি",
            "Dentist": "দন্তচিকিৎসক", "Vitamins": "ভিটামিন", "Electricity": "বিদ্যুৎ",
            "Phone plan": "ফোন প্ল্যান", "Logo design": "লোগো ডিজাইন", "Ramen": "রামেন",
            "Bakery": "বেকারি", "Dinner, split 3 ways": "রাতের খাবার, ৩ ভাগে", "Card": "কার্ড",
            "Cash": "নগদ", "Savings": "সঞ্চয়", "ATM": "এটিএম",
            "Checking": "চলতি হিসাব", "Emergency Fund": "জরুরি তহবিল", "Travel": "ভ্রমণ",
            "Investments": "বিনিয়োগ",
        ],
        "ca": [
            "Food": "Menjar", "Groceries": "Queviures", "Transport": "Transport",
            "Coffee": "Cafè", "Shopping": "Compres", "Entertainment": "Oci",
            "Bills": "Factures", "Health": "Salut", "Salary": "Nòmina",
            "Freelance": "Freelance", "Blue Bottle": "Cafeteria", "Flat white": "Flat white",
            "Oat latte": "Llatte d'avena", "Cold brew": "Cold brew", "Dinner – Ramen": "Sopar – Ramen",
            "Thai with Mia": "Tailandès amb la Mia", "Pizza night": "Nit de pizza", "Sushi": "Sushi",
            "Lunch": "Dinar", "Lunch with Sam": "Dinar amb en Sam", "Poke bowl": "Poke",
            "Sandwich": "Entrepà", "Whole Foods": "Supermercat", "Trader Joe's": "Compra setmanal",
            "Costco": "Compra gran", "Farmers market": "Mercat", "Metro card": "Targeta de metro",
            "Lyft": "Taxi", "Parking": "Aparcament", "New sneakers": "Vambes noves",
            "Desk lamp": "Llum d'escriptori", "Cinema": "Cinema", "Concert tickets": "Entrades de concert",
            "Bowling": "Bitlles", "Museum": "Museu", "Pharmacy": "Farmàcia",
            "Dentist": "Dentista", "Vitamins": "Vitamines", "Electricity": "Electricitat",
            "Phone plan": "Tarifa mòbil", "Logo design": "Disseny de logotip", "Ramen": "Ramen",
            "Bakery": "Forn de pa", "Dinner, split 3 ways": "Sopar, dividit entre 3", "Card": "Targeta",
            "Cash": "Efectiu", "Savings": "Estalvis", "ATM": "Caixer",
            "Checking": "Compte corrent", "Emergency Fund": "Fons d'emergència", "Travel": "Viatges",
            "Investments": "Inversions",
        ],
        "cs": [
            "Food": "Jídlo", "Groceries": "Potraviny", "Transport": "Doprava",
            "Coffee": "Káva", "Shopping": "Nákupy", "Entertainment": "Zábava",
            "Bills": "Účty", "Health": "Zdraví", "Salary": "Plat",
            "Freelance": "Freelance", "Blue Bottle": "Kavárna", "Flat white": "Flat white",
            "Oat latte": "Ovesné latte", "Cold brew": "Cold brew", "Dinner – Ramen": "Večeře – ramen",
            "Thai with Mia": "Thajské s Mií", "Pizza night": "Pizza večer", "Sushi": "Sushi",
            "Lunch": "Oběd", "Lunch with Sam": "Oběd se Samem", "Poke bowl": "Poke bowl",
            "Sandwich": "Sendvič", "Whole Foods": "Supermarket", "Trader Joe's": "Týdenní nákup",
            "Costco": "Velký nákup", "Farmers market": "Farmářský trh", "Metro card": "Jízdenka na metro",
            "Lyft": "Taxi", "Parking": "Parkování", "New sneakers": "Nové tenisky",
            "Desk lamp": "Stolní lampa", "Cinema": "Kino", "Concert tickets": "Lístky na koncert",
            "Bowling": "Bowling", "Museum": "Muzeum", "Pharmacy": "Lékárna",
            "Dentist": "Zubař", "Vitamins": "Vitamíny", "Electricity": "Elektřina",
            "Phone plan": "Mobilní tarif", "Logo design": "Návrh loga", "Ramen": "Ramen",
            "Bakery": "Pekárna", "Dinner, split 3 ways": "Večeře, rozdělená na 3", "Card": "Karta",
            "Cash": "Hotovost", "Savings": "Úspory", "ATM": "Bankomat",
            "Checking": "Běžný účet", "Emergency Fund": "Rezerva", "Travel": "Cestování",
            "Investments": "Investice",
        ],
        "da": [
            "Food": "Mad", "Groceries": "Dagligvarer", "Transport": "Transport",
            "Coffee": "Kaffe", "Shopping": "Shopping", "Entertainment": "Fritid",
            "Bills": "Regninger", "Health": "Sundhed", "Salary": "Løn",
            "Freelance": "Freelance", "Blue Bottle": "Café", "Flat white": "Flat white",
            "Oat latte": "Havrelatte", "Cold brew": "Cold brew", "Dinner – Ramen": "Aftensmad – Ramen",
            "Thai with Mia": "Thai med Mia", "Pizza night": "Pizzaaften", "Sushi": "Sushi",
            "Lunch": "Frokost", "Lunch with Sam": "Frokost med Sam", "Poke bowl": "Poke bowl",
            "Sandwich": "Sandwich", "Whole Foods": "Supermarked", "Trader Joe's": "Ugens indkøb",
            "Costco": "Storindkøb", "Farmers market": "Bondemarked", "Metro card": "Metrokort",
            "Lyft": "Taxa", "Parking": "Parkering", "New sneakers": "Nye sneakers",
            "Desk lamp": "Skrivebordslampe", "Cinema": "Biograf", "Concert tickets": "Koncertbilletter",
            "Bowling": "Bowling", "Museum": "Museum", "Pharmacy": "Apotek",
            "Dentist": "Tandlæge", "Vitamins": "Vitaminer", "Electricity": "El",
            "Phone plan": "Mobilabonnement", "Logo design": "Logodesign", "Ramen": "Ramen",
            "Bakery": "Bager", "Dinner, split 3 ways": "Aftensmad, delt på 3", "Card": "Kort",
            "Cash": "Kontanter", "Savings": "Opsparing", "ATM": "Hæveautomat",
            "Checking": "Lønkonto", "Emergency Fund": "Nødfond", "Travel": "Rejser",
            "Investments": "Investeringer",
        ],
        "el": [
            "Food": "Φαγητό", "Groceries": "Σούπερ μάρκετ", "Transport": "Μεταφορές",
            "Coffee": "Καφές", "Shopping": "Αγορές", "Entertainment": "Διασκέδαση",
            "Bills": "Λογαριασμοί", "Health": "Υγεία", "Salary": "Μισθός",
            "Freelance": "Freelance", "Blue Bottle": "Καφετέρια", "Flat white": "Φλατ γουάιτ",
            "Oat latte": "Λάτε βρώμης", "Cold brew": "Κολντ μπρου", "Dinner – Ramen": "Δείπνο – Ράμεν",
            "Thai with Mia": "Ταϊλανδέζικο με τη Μία", "Pizza night": "Βραδιά πίτσας", "Sushi": "Σούσι",
            "Lunch": "Μεσημεριανό", "Lunch with Sam": "Μεσημεριανό με τον Σαμ", "Poke bowl": "Πόκε",
            "Sandwich": "Σάντουιτς", "Whole Foods": "Υπεραγορά", "Trader Joe's": "Εβδομαδιαία ψώνια",
            "Costco": "Μεγάλα ψώνια", "Farmers market": "Λαϊκή αγορά", "Metro card": "Κάρτα μετρό",
            "Lyft": "Ταξί", "Parking": "Πάρκινγκ", "New sneakers": "Νέα αθλητικά παπούτσια",
            "Desk lamp": "Φωτιστικό γραφείου", "Cinema": "Σινεμά", "Concert tickets": "Εισιτήρια συναυλίας",
            "Bowling": "Μπόουλινγκ", "Museum": "Μουσείο", "Pharmacy": "Φαρμακείο",
            "Dentist": "Οδοντίατρος", "Vitamins": "Βιταμίνες", "Electricity": "Ρεύμα",
            "Phone plan": "Πρόγραμμα κινητού", "Logo design": "Σχεδιασμός λογοτύπου", "Ramen": "Ράμεν",
            "Bakery": "Αρτοποιείο", "Dinner, split 3 ways": "Δείπνο, μοιρασμένο στα 3", "Card": "Κάρτα",
            "Cash": "Μετρητά", "Savings": "Αποταμιεύσεις", "ATM": "ATM",
            "Checking": "Τρεχούμενος", "Emergency Fund": "Αποθεματικό", "Travel": "Ταξίδια",
            "Investments": "Επενδύσεις",
        ],
        "fi": [
            "Food": "Ruoka", "Groceries": "Päivittäistavarat", "Transport": "Liikenne",
            "Coffee": "Kahvi", "Shopping": "Ostokset", "Entertainment": "Viihde",
            "Bills": "Laskut", "Health": "Terveys", "Salary": "Palkka",
            "Freelance": "Freelance", "Blue Bottle": "Kahvila", "Flat white": "Flat white",
            "Oat latte": "Kauralatte", "Cold brew": "Cold brew", "Dinner – Ramen": "Illallinen – ramen",
            "Thai with Mia": "Thai Mian kanssa", "Pizza night": "Pizzailta", "Sushi": "Sushi",
            "Lunch": "Lounas", "Lunch with Sam": "Lounas Samin kanssa", "Poke bowl": "Poke bowl",
            "Sandwich": "Voileipä", "Whole Foods": "Supermarket", "Trader Joe's": "Viikon ruokaostokset",
            "Costco": "Isot ostokset", "Farmers market": "Kauppatori", "Metro card": "Metrolippu",
            "Lyft": "Taksi", "Parking": "Pysäköinti", "New sneakers": "Uudet lenkkarit",
            "Desk lamp": "Työpöytälamppu", "Cinema": "Elokuvat", "Concert tickets": "Konserttiliput",
            "Bowling": "Keilaus", "Museum": "Museo", "Pharmacy": "Apteekki",
            "Dentist": "Hammaslääkäri", "Vitamins": "Vitamiinit", "Electricity": "Sähkö",
            "Phone plan": "Puhelinliittymä", "Logo design": "Logosuunnittelu", "Ramen": "Ramen",
            "Bakery": "Leipomo", "Dinner, split 3 ways": "Illallinen, jaettu kolmeen", "Card": "Kortti",
            "Cash": "Käteinen", "Savings": "Säästöt", "ATM": "Pankkiautomaatti",
            "Checking": "Käyttötili", "Emergency Fund": "Hätärahasto", "Travel": "Matkat",
            "Investments": "Sijoitukset",
        ],
        "gu": [
            "Food": "ખોરાક", "Groceries": "કરિયાણું", "Transport": "મુસાફરી",
            "Coffee": "કૉફી", "Shopping": "ખરીદી", "Entertainment": "મનોરંજન",
            "Bills": "બિલ", "Health": "આરોગ્ય", "Salary": "પગાર",
            "Freelance": "ફ્રીલાન્સ", "Blue Bottle": "કૅફે", "Flat white": "ફ્લેટ વ્હાઇટ",
            "Oat latte": "ઓટ લાટે", "Cold brew": "કોલ્ડ બ્રૂ", "Dinner – Ramen": "રાત્રિભોજન – રામેન",
            "Thai with Mia": "મિયા સાથે થાઈ", "Pizza night": "પિઝા નાઇટ", "Sushi": "સુશી",
            "Lunch": "બપોરનું ભોજન", "Lunch with Sam": "સેમ સાથે લંચ", "Poke bowl": "પોક બાઉલ",
            "Sandwich": "સેન્ડવિચ", "Whole Foods": "સુપરમાર્કેટ", "Trader Joe's": "અઠવાડિયાની ખરીદી",
            "Costco": "જથ્થાબંધ ખરીદી", "Farmers market": "ખેડૂત બજાર", "Metro card": "મેટ્રો કાર્ડ",
            "Lyft": "ટેક્સી", "Parking": "પાર્કિંગ", "New sneakers": "નવા સ્નીકર્સ",
            "Desk lamp": "ડેસ્ક લૅમ્પ", "Cinema": "સિનેમા", "Concert tickets": "કૉન્સર્ટ ટિકિટ",
            "Bowling": "બોલિંગ", "Museum": "સંગ્રહાલય", "Pharmacy": "દવાની દુકાન",
            "Dentist": "દંતચિકિત્સક", "Vitamins": "વિટામિન", "Electricity": "વીજળી",
            "Phone plan": "ફોન પ્લાન", "Logo design": "લોગો ડિઝાઇન", "Ramen": "રામેન",
            "Bakery": "બેકરી", "Dinner, split 3 ways": "રાત્રિભોજન, ૩ ભાગમાં", "Card": "કાર્ડ",
            "Cash": "રોકડ", "Savings": "બચત", "ATM": "એટીએમ",
            "Checking": "ચાલુ ખાતું", "Emergency Fund": "કટોકટી ફંડ", "Travel": "પ્રવાસ",
            "Investments": "રોકાણ",
        ],
        "he": [
            "Food": "אוכל", "Groceries": "מכולת", "Transport": "תחבורה",
            "Coffee": "קפה", "Shopping": "קניות", "Entertainment": "בילויים",
            "Bills": "חשבונות", "Health": "בריאות", "Salary": "משכורת",
            "Freelance": "פרילנס", "Blue Bottle": "בית קפה", "Flat white": "פלאט וייט",
            "Oat latte": "לאטה שיבולת שועל", "Cold brew": "קולד ברו", "Dinner – Ramen": "ארוחת ערב – ראמן",
            "Thai with Mia": "תאילנדי עם מיה", "Pizza night": "ערב פיצה", "Sushi": "סושי",
            "Lunch": "ארוחת צהריים", "Lunch with Sam": "צהריים עם סם", "Poke bowl": "פוקה בול",
            "Sandwich": "סנדוויץ׳", "Whole Foods": "סופרמרקט", "Trader Joe's": "קניות שבועיות",
            "Costco": "קנייה גדולה", "Farmers market": "שוק איכרים", "Metro card": "כרטיס נסיעה",
            "Lyft": "מונית", "Parking": "חניה", "New sneakers": "נעלי ספורט חדשות",
            "Desk lamp": "מנורת שולחן", "Cinema": "קולנוע", "Concert tickets": "כרטיסים להופעה",
            "Bowling": "באולינג", "Museum": "מוזיאון", "Pharmacy": "בית מרקחת",
            "Dentist": "רופא שיניים", "Vitamins": "ויטמינים", "Electricity": "חשמל",
            "Phone plan": "חבילת סלולר", "Logo design": "עיצוב לוגו", "Ramen": "ראמן",
            "Bakery": "מאפייה", "Dinner, split 3 ways": "ארוחת ערב, חלוקה ל-3", "Card": "כרטיס",
            "Cash": "מזומן", "Savings": "חיסכון", "ATM": "כספומט",
            "Checking": "עו״ש", "Emergency Fund": "קרן חירום", "Travel": "נסיעות",
            "Investments": "השקעות",
        ],
        "hi": [
            "Food": "खाना", "Groceries": "किराना", "Transport": "यातायात",
            "Coffee": "कॉफ़ी", "Shopping": "खरीदारी", "Entertainment": "मनोरंजन",
            "Bills": "बिल", "Health": "स्वास्थ्य", "Salary": "वेतन",
            "Freelance": "फ़्रीलांस", "Blue Bottle": "कैफ़े", "Flat white": "फ़्लैट व्हाइट",
            "Oat latte": "ओट लाते", "Cold brew": "कोल्ड ब्रू", "Dinner – Ramen": "रात का खाना – रेमन",
            "Thai with Mia": "मिया के साथ थाई", "Pizza night": "पिज़्ज़ा नाइट", "Sushi": "सुशी",
            "Lunch": "दोपहर का खाना", "Lunch with Sam": "सैम के साथ लंच", "Poke bowl": "पोक बाउल",
            "Sandwich": "सैंडविच", "Whole Foods": "सुपरमार्केट", "Trader Joe's": "हफ़्ते की खरीदारी",
            "Costco": "थोक खरीदारी", "Farmers market": "किसान बाज़ार", "Metro card": "मेट्रो कार्ड",
            "Lyft": "टैक्सी", "Parking": "पार्किंग", "New sneakers": "नए स्नीकर्स",
            "Desk lamp": "डेस्क लैंप", "Cinema": "सिनेमा", "Concert tickets": "कॉन्सर्ट टिकट",
            "Bowling": "बॉलिंग", "Museum": "संग्रहालय", "Pharmacy": "दवाखाना",
            "Dentist": "दंत चिकित्सक", "Vitamins": "विटामिन", "Electricity": "बिजली",
            "Phone plan": "फ़ोन प्लान", "Logo design": "लोगो डिज़ाइन", "Ramen": "रेमन",
            "Bakery": "बेकरी", "Dinner, split 3 ways": "रात का खाना, 3 में बँटा", "Card": "कार्ड",
            "Cash": "नकद", "Savings": "बचत", "ATM": "एटीएम",
            "Checking": "चालू खाता", "Emergency Fund": "आपातकालीन निधि", "Travel": "यात्रा",
            "Investments": "निवेश",
        ],
        "hr": [
            "Food": "Hrana", "Groceries": "Namirnice", "Transport": "Prijevoz",
            "Coffee": "Kava", "Shopping": "Kupnja", "Entertainment": "Zabava",
            "Bills": "Računi", "Health": "Zdravlje", "Salary": "Plaća",
            "Freelance": "Freelance", "Blue Bottle": "Kafić", "Flat white": "Flat white",
            "Oat latte": "Latte s zobenim mlijekom", "Cold brew": "Cold brew", "Dinner – Ramen": "Večera – ramen",
            "Thai with Mia": "Tajlandska hrana s Mijom", "Pizza night": "Večer pizze", "Sushi": "Sushi",
            "Lunch": "Ručak", "Lunch with Sam": "Ručak sa Samom", "Poke bowl": "Poke bowl",
            "Sandwich": "Sendvič", "Whole Foods": "Supermarket", "Trader Joe's": "Tjedna kupnja",
            "Costco": "Velika kupnja", "Farmers market": "Tržnica", "Metro card": "Karta za metro",
            "Lyft": "Taksi", "Parking": "Parking", "New sneakers": "Nove tenisice",
            "Desk lamp": "Stolna lampa", "Cinema": "Kino", "Concert tickets": "Ulaznice za koncert",
            "Bowling": "Kuglanje", "Museum": "Muzej", "Pharmacy": "Ljekarna",
            "Dentist": "Zubar", "Vitamins": "Vitamini", "Electricity": "Struja",
            "Phone plan": "Mobilni paket", "Logo design": "Dizajn logotipa", "Ramen": "Ramen",
            "Bakery": "Pekara", "Dinner, split 3 ways": "Večera, podijeljena na 3", "Card": "Kartica",
            "Cash": "Gotovina", "Savings": "Štednja", "ATM": "Bankomat",
            "Checking": "Tekući račun", "Emergency Fund": "Pričuva", "Travel": "Putovanja",
            "Investments": "Ulaganja",
        ],
        "hu": [
            "Food": "Étel", "Groceries": "Élelmiszer", "Transport": "Közlekedés",
            "Coffee": "Kávé", "Shopping": "Vásárlás", "Entertainment": "Szórakozás",
            "Bills": "Számlák", "Health": "Egészség", "Salary": "Fizetés",
            "Freelance": "Szabadúszás", "Blue Bottle": "Kávézó", "Flat white": "Flat white",
            "Oat latte": "Zabtejes latte", "Cold brew": "Cold brew", "Dinner – Ramen": "Vacsora – ramen",
            "Thai with Mia": "Thai Miával", "Pizza night": "Pizzaest", "Sushi": "Sushi",
            "Lunch": "Ebéd", "Lunch with Sam": "Ebéd Sammel", "Poke bowl": "Poke bowl",
            "Sandwich": "Szendvics", "Whole Foods": "Szupermarket", "Trader Joe's": "Heti bevásárlás",
            "Costco": "Nagybevásárlás", "Farmers market": "Piac", "Metro card": "Metrójegy",
            "Lyft": "Taxi", "Parking": "Parkolás", "New sneakers": "Új sportcipő",
            "Desk lamp": "Asztali lámpa", "Cinema": "Mozi", "Concert tickets": "Koncertjegyek",
            "Bowling": "Bowling", "Museum": "Múzeum", "Pharmacy": "Gyógyszertár",
            "Dentist": "Fogorvos", "Vitamins": "Vitaminok", "Electricity": "Áram",
            "Phone plan": "Mobilcsomag", "Logo design": "Logótervezés", "Ramen": "Ramen",
            "Bakery": "Pékség", "Dinner, split 3 ways": "Vacsora, 3 felé osztva", "Card": "Kártya",
            "Cash": "Készpénz", "Savings": "Megtakarítás", "ATM": "Bankautomata",
            "Checking": "Folyószámla", "Emergency Fund": "Vésztartalék", "Travel": "Utazás",
            "Investments": "Befektetések",
        ],
        "id": [
            "Food": "Makanan", "Groceries": "Belanja Harian", "Transport": "Transportasi",
            "Coffee": "Kopi", "Shopping": "Belanja", "Entertainment": "Hiburan",
            "Bills": "Tagihan", "Health": "Kesehatan", "Salary": "Gaji",
            "Freelance": "Freelance", "Blue Bottle": "Kafe", "Flat white": "Flat white",
            "Oat latte": "Latte oat", "Cold brew": "Cold brew", "Dinner – Ramen": "Makan malam – Ramen",
            "Thai with Mia": "Masakan Thailand bareng Mia", "Pizza night": "Malam pizza", "Sushi": "Sushi",
            "Lunch": "Makan siang", "Lunch with Sam": "Makan siang bareng Sam", "Poke bowl": "Poke bowl",
            "Sandwich": "Sandwich", "Whole Foods": "Supermarket", "Trader Joe's": "Belanja mingguan",
            "Costco": "Belanja bulanan", "Farmers market": "Pasar tani", "Metro card": "Kartu MRT",
            "Lyft": "Taksi", "Parking": "Parkir", "New sneakers": "Sepatu baru",
            "Desk lamp": "Lampu meja", "Cinema": "Bioskop", "Concert tickets": "Tiket konser",
            "Bowling": "Boling", "Museum": "Museum", "Pharmacy": "Apotek",
            "Dentist": "Dokter gigi", "Vitamins": "Vitamin", "Electricity": "Listrik",
            "Phone plan": "Paket data", "Logo design": "Desain logo", "Ramen": "Ramen",
            "Bakery": "Toko roti", "Dinner, split 3 ways": "Makan malam, patungan 3", "Card": "Kartu",
            "Cash": "Tunai", "Savings": "Tabungan", "ATM": "ATM",
            "Checking": "Rekening", "Emergency Fund": "Dana darurat", "Travel": "Liburan",
            "Investments": "Investasi",
        ],
        "kn": [
            "Food": "ಊಟ", "Groceries": "ದಿನಸಿ", "Transport": "ಸಾರಿಗೆ",
            "Coffee": "ಕಾಫಿ", "Shopping": "ಖರೀದಿ", "Entertainment": "ಮನರಂಜನೆ",
            "Bills": "ಬಿಲ್‌ಗಳು", "Health": "ಆರೋಗ್ಯ", "Salary": "ಸಂಬಳ",
            "Freelance": "ಫ್ರೀಲಾನ್ಸ್", "Blue Bottle": "ಕೆಫೆ", "Flat white": "ಫ್ಲಾಟ್ ವೈಟ್",
            "Oat latte": "ಓಟ್ ಲ್ಯಾಟೆ", "Cold brew": "ಕೋಲ್ಡ್ ಬ್ರೂ", "Dinner – Ramen": "ರಾತ್ರಿ ಊಟ – ರಾಮೆನ್",
            "Thai with Mia": "ಮಿಯಾ ಜೊತೆ ಥಾಯ್", "Pizza night": "ಪಿಜ್ಜಾ ನೈಟ್", "Sushi": "ಸುಶಿ",
            "Lunch": "ಮಧ್ಯಾಹ್ನದ ಊಟ", "Lunch with Sam": "ಸ್ಯಾಮ್ ಜೊತೆ ಲಂಚ್", "Poke bowl": "ಪೋಕ್ ಬೌಲ್",
            "Sandwich": "ಸ್ಯಾಂಡ್‌ವಿಚ್", "Whole Foods": "ಸೂಪರ್‌ಮಾರ್ಕೆಟ್", "Trader Joe's": "ವಾರದ ದಿನಸಿ",
            "Costco": "ಸಗಟು ಖರೀದಿ", "Farmers market": "ರೈತರ ಸಂತೆ", "Metro card": "ಮೆಟ್ರೋ ಕಾರ್ಡ್",
            "Lyft": "ಟ್ಯಾಕ್ಸಿ", "Parking": "ಪಾರ್ಕಿಂಗ್", "New sneakers": "ಹೊಸ ಸ್ನೀಕರ್ಸ್",
            "Desk lamp": "ಡೆಸ್ಕ್ ಲ್ಯಾಂಪ್", "Cinema": "ಸಿನಿಮಾ", "Concert tickets": "ಸಂಗೀತ ಕಛೇರಿ ಟಿಕೆಟ್",
            "Bowling": "ಬೌಲಿಂಗ್", "Museum": "ವಸ್ತುಸಂಗ್ರಹಾಲಯ", "Pharmacy": "ಔಷಧಾಲಯ",
            "Dentist": "ದಂತವೈದ್ಯ", "Vitamins": "ವಿಟಮಿನ್", "Electricity": "ವಿದ್ಯುತ್",
            "Phone plan": "ಫೋನ್ ಪ್ಲಾನ್", "Logo design": "ಲೋಗೋ ವಿನ್ಯಾಸ", "Ramen": "ರಾಮೆನ್",
            "Bakery": "ಬೇಕರಿ", "Dinner, split 3 ways": "ರಾತ್ರಿ ಊಟ, ೩ ಭಾಗ", "Card": "ಕಾರ್ಡ್",
            "Cash": "ನಗದು", "Savings": "ಉಳಿತಾಯ", "ATM": "ಎಟಿಎಂ",
            "Checking": "ಚಾಲ್ತಿ ಖಾತೆ", "Emergency Fund": "ತುರ್ತು ನಿಧಿ", "Travel": "ಪ್ರಯಾಣ",
            "Investments": "ಹೂಡಿಕೆಗಳು",
        ],
        "ml": [
            "Food": "ഭക്ഷണം", "Groceries": "പലചരക്ക്", "Transport": "യാത്ര",
            "Coffee": "കാപ്പി", "Shopping": "ഷോപ്പിംഗ്", "Entertainment": "വിനോദം",
            "Bills": "ബില്ലുകൾ", "Health": "ആരോഗ്യം", "Salary": "ശമ്പളം",
            "Freelance": "ഫ്രീലാൻസ്", "Blue Bottle": "കഫേ", "Flat white": "ഫ്ലാറ്റ് വൈറ്റ്",
            "Oat latte": "ഓട്ട് ലാറ്റെ", "Cold brew": "കോൾഡ് ബ്രൂ", "Dinner – Ramen": "അത്താഴം – റാമെൻ",
            "Thai with Mia": "മിയയ്‌ക്കൊപ്പം തായ്", "Pizza night": "പിസ്സ നൈറ്റ്", "Sushi": "സുഷി",
            "Lunch": "ഉച്ചഭക്ഷണം", "Lunch with Sam": "സാമിനൊപ്പം ലഞ്ച്", "Poke bowl": "പോക്ക് ബൗൾ",
            "Sandwich": "സാൻഡ്‌വിച്ച്", "Whole Foods": "സൂപ്പർമാർക്കറ്റ്", "Trader Joe's": "ആഴ്ചയിലെ പലചരക്ക്",
            "Costco": "മൊത്ത വാങ്ങൽ", "Farmers market": "കർഷക ചന്ത", "Metro card": "മെട്രോ കാർഡ്",
            "Lyft": "ടാക്സി", "Parking": "പാർക്കിംഗ്", "New sneakers": "പുതിയ സ്നീക്കറുകൾ",
            "Desk lamp": "ഡെസ്ക് ലാമ്പ്", "Cinema": "സിനിമ", "Concert tickets": "കച്ചേരി ടിക്കറ്റ്",
            "Bowling": "ബൗളിംഗ്", "Museum": "മ്യൂസിയം", "Pharmacy": "ഫാർമസി",
            "Dentist": "ദന്തഡോക്ടർ", "Vitamins": "വിറ്റാമിനുകൾ", "Electricity": "വൈദ്യുതി",
            "Phone plan": "ഫോൺ പ്ലാൻ", "Logo design": "ലോഗോ ഡിസൈൻ", "Ramen": "റാമെൻ",
            "Bakery": "ബേക്കറി", "Dinner, split 3 ways": "അത്താഴം, 3 ആയി വിഭജിച്ചത്", "Card": "കാർഡ്",
            "Cash": "പണം", "Savings": "സമ്പാദ്യം", "ATM": "എടിഎം",
            "Checking": "കറന്റ് അക്കൗണ്ട്", "Emergency Fund": "അടിയന്തര ഫണ്ട്", "Travel": "യാത്ര",
            "Investments": "നിക്ഷേപങ്ങൾ",
        ],
        "mr": [
            "Food": "जेवण", "Groceries": "किराणा", "Transport": "प्रवास",
            "Coffee": "कॉफी", "Shopping": "खरेदी", "Entertainment": "मनोरंजन",
            "Bills": "बिले", "Health": "आरोग्य", "Salary": "पगार",
            "Freelance": "फ्रीलान्स", "Blue Bottle": "कॅफे", "Flat white": "फ्लॅट व्हाइट",
            "Oat latte": "ओट लाते", "Cold brew": "कोल्ड ब्रू", "Dinner – Ramen": "रात्रीचे जेवण – रामेन",
            "Thai with Mia": "मियासोबत थाई", "Pizza night": "पिझ्झा नाईट", "Sushi": "सुशी",
            "Lunch": "दुपारचे जेवण", "Lunch with Sam": "सॅमसोबत लंच", "Poke bowl": "पोक बाउल",
            "Sandwich": "सँडविच", "Whole Foods": "सुपरमार्केट", "Trader Joe's": "आठवड्याची खरेदी",
            "Costco": "घाऊक खरेदी", "Farmers market": "शेतकरी बाजार", "Metro card": "मेट्रो कार्ड",
            "Lyft": "टॅक्सी", "Parking": "पार्किंग", "New sneakers": "नवीन स्नीकर्स",
            "Desk lamp": "डेस्क लॅम्प", "Cinema": "सिनेमा", "Concert tickets": "कॉन्सर्ट तिकिटे",
            "Bowling": "बॉलिंग", "Museum": "संग्रहालय", "Pharmacy": "औषधालय",
            "Dentist": "दंतवैद्य", "Vitamins": "जीवनसत्त्वे", "Electricity": "वीज",
            "Phone plan": "फोन प्लॅन", "Logo design": "लोगो डिझाइन", "Ramen": "रामेन",
            "Bakery": "बेकरी", "Dinner, split 3 ways": "रात्रीचे जेवण, ३ जणांत विभागले", "Card": "कार्ड",
            "Cash": "रोख", "Savings": "बचत", "ATM": "एटीएम",
            "Checking": "चालू खाते", "Emergency Fund": "आपत्कालीन निधी", "Travel": "प्रवास",
            "Investments": "गुंतवणूक",
        ],
        "ms": [
            "Food": "Makanan", "Groceries": "Barangan Runcit", "Transport": "Pengangkutan",
            "Coffee": "Kopi", "Shopping": "Membeli-belah", "Entertainment": "Hiburan",
            "Bills": "Bil", "Health": "Kesihatan", "Salary": "Gaji",
            "Freelance": "Pekerja bebas", "Blue Bottle": "Kafe", "Flat white": "Flat white",
            "Oat latte": "Latte oat", "Cold brew": "Cold brew", "Dinner – Ramen": "Makan malam – Ramen",
            "Thai with Mia": "Masakan Thai dengan Mia", "Pizza night": "Malam pizza", "Sushi": "Sushi",
            "Lunch": "Makan tengah hari", "Lunch with Sam": "Makan tengah hari dengan Sam", "Poke bowl": "Poke bowl",
            "Sandwich": "Sandwic", "Whole Foods": "Pasar raya", "Trader Joe's": "Barang runcit mingguan",
            "Costco": "Beli borong", "Farmers market": "Pasar tani", "Metro card": "Kad transit",
            "Lyft": "Teksi", "Parking": "Tempat letak kereta", "New sneakers": "Kasut sukan baharu",
            "Desk lamp": "Lampu meja", "Cinema": "Pawagam", "Concert tickets": "Tiket konsert",
            "Bowling": "Boling", "Museum": "Muzium", "Pharmacy": "Farmasi",
            "Dentist": "Doktor gigi", "Vitamins": "Vitamin", "Electricity": "Elektrik",
            "Phone plan": "Pelan telefon", "Logo design": "Reka bentuk logo", "Ramen": "Ramen",
            "Bakery": "Kedai roti", "Dinner, split 3 ways": "Makan malam, kongsi 3", "Card": "Kad",
            "Cash": "Tunai", "Savings": "Simpanan", "ATM": "ATM",
            "Checking": "Akaun semasa", "Emergency Fund": "Dana kecemasan", "Travel": "Pelancongan",
            "Investments": "Pelaburan",
        ],
        "nb": [
            "Food": "Mat", "Groceries": "Dagligvarer", "Transport": "Transport",
            "Coffee": "Kaffe", "Shopping": "Shopping", "Entertainment": "Underholdning",
            "Bills": "Regninger", "Health": "Helse", "Salary": "Lønn",
            "Freelance": "Frilans", "Blue Bottle": "Kafé", "Flat white": "Flat white",
            "Oat latte": "Havrelatte", "Cold brew": "Cold brew", "Dinner – Ramen": "Middag – ramen",
            "Thai with Mia": "Thai med Mia", "Pizza night": "Pizzakveld", "Sushi": "Sushi",
            "Lunch": "Lunsj", "Lunch with Sam": "Lunsj med Sam", "Poke bowl": "Poke bowl",
            "Sandwich": "Sandwich", "Whole Foods": "Supermarked", "Trader Joe's": "Ukens handel",
            "Costco": "Storhandel", "Farmers market": "Bondens marked", "Metro card": "T-banebillett",
            "Lyft": "Taxi", "Parking": "Parkering", "New sneakers": "Nye joggesko",
            "Desk lamp": "Skrivebordslampe", "Cinema": "Kino", "Concert tickets": "Konsertbilletter",
            "Bowling": "Bowling", "Museum": "Museum", "Pharmacy": "Apotek",
            "Dentist": "Tannlege", "Vitamins": "Vitaminer", "Electricity": "Strøm",
            "Phone plan": "Mobilabonnement", "Logo design": "Logodesign", "Ramen": "Ramen",
            "Bakery": "Bakeri", "Dinner, split 3 ways": "Middag, delt på 3", "Card": "Kort",
            "Cash": "Kontanter", "Savings": "Sparing", "ATM": "Minibank",
            "Checking": "Brukskonto", "Emergency Fund": "Nødfond", "Travel": "Reiser",
            "Investments": "Investeringer",
        ],
        "or": [
            "Food": "ଖାଦ୍ୟ", "Groceries": "ମୁଦିଖାନା", "Transport": "ଯାତାୟାତ",
            "Coffee": "କଫି", "Shopping": "କିଣାକିଣି", "Entertainment": "ମନୋରଞ୍ଜନ",
            "Bills": "ବିଲ୍", "Health": "ସ୍ୱାସ୍ଥ୍ୟ", "Salary": "ଦରମା",
            "Freelance": "ଫ୍ରିଲାନ୍ସ", "Blue Bottle": "କାଫେ", "Flat white": "ଫ୍ଲାଟ ହ୍ୱାଇଟ୍",
            "Oat latte": "ଓଟ୍ ଲାଟେ", "Cold brew": "କୋଲ୍ଡ ବ୍ରୁ", "Dinner – Ramen": "ରାତ୍ରୀ ଭୋଜନ – ରାମେନ୍",
            "Thai with Mia": "ମିଆଙ୍କ ସହ ଥାଇ", "Pizza night": "ପିଜ୍ଜା ନାଇଟ୍", "Sushi": "ସୁସି",
            "Lunch": "ମଧ୍ୟାହ୍ନ ଭୋଜନ", "Lunch with Sam": "ସାମ୍ ସହ ଲଞ୍ଚ", "Poke bowl": "ପୋକ୍ ବାଉଲ୍",
            "Sandwich": "ସାଣ୍ଡୱିଚ୍", "Whole Foods": "ସୁପରମାର୍କେଟ୍", "Trader Joe's": "ସାପ୍ତାହିକ କିଣାକିଣି",
            "Costco": "ଥୋକ କିଣାକିଣି", "Farmers market": "ଚାଷୀ ବଜାର", "Metro card": "ମେଟ୍ରୋ କାର୍ଡ",
            "Lyft": "ଟ୍ୟାକ୍ସି", "Parking": "ପାର୍କିଂ", "New sneakers": "ନୂଆ ସ୍ନିକର୍ସ",
            "Desk lamp": "ଡେସ୍କ ଲାମ୍ପ", "Cinema": "ସିନେମା", "Concert tickets": "କନସର୍ଟ ଟିକେଟ୍",
            "Bowling": "ବୋଲିଂ", "Museum": "ସଂଗ୍ରହାଳୟ", "Pharmacy": "ଫାର୍ମାସି",
            "Dentist": "ଦନ୍ତ ଚିକିତ୍ସକ", "Vitamins": "ଭିଟାମିନ୍", "Electricity": "ବିଦ୍ୟୁତ୍",
            "Phone plan": "ଫୋନ୍ ପ୍ଲାନ୍", "Logo design": "ଲୋଗୋ ଡିଜାଇନ୍", "Ramen": "ରାମେନ୍",
            "Bakery": "ବେକେରି", "Dinner, split 3 ways": "ରାତ୍ରୀ ଭୋଜନ, ୩ ଭାଗରେ", "Card": "କାର୍ଡ",
            "Cash": "ନଗଦ", "Savings": "ସଞ୍ଚୟ", "ATM": "ଏଟିଏମ୍",
            "Checking": "ଚଳନ୍ତି ଖାତା", "Emergency Fund": "ଜରୁରୀ ପାଣ୍ଠି", "Travel": "ଭ୍ରମଣ",
            "Investments": "ନିବେଶ",
        ],
        "pa": [
            "Food": "ਖਾਣਾ", "Groceries": "ਕਰਿਆਨਾ", "Transport": "ਆਵਾਜਾਈ",
            "Coffee": "ਕੌਫ਼ੀ", "Shopping": "ਖਰੀਦਦਾਰੀ", "Entertainment": "ਮਨੋਰੰਜਨ",
            "Bills": "ਬਿੱਲ", "Health": "ਸਿਹਤ", "Salary": "ਤਨਖਾਹ",
            "Freelance": "ਫ੍ਰੀਲਾਂਸ", "Blue Bottle": "ਕੈਫੇ", "Flat white": "ਫਲੈਟ ਵਾਈਟ",
            "Oat latte": "ਓਟ ਲੈਟੇ", "Cold brew": "ਕੋਲਡ ਬਰੂ", "Dinner – Ramen": "ਰਾਤ ਦਾ ਖਾਣਾ – ਰਾਮੇਨ",
            "Thai with Mia": "ਮੀਆ ਨਾਲ ਥਾਈ", "Pizza night": "ਪੀਜ਼ਾ ਨਾਈਟ", "Sushi": "ਸੁਸ਼ੀ",
            "Lunch": "ਦੁਪਹਿਰ ਦਾ ਖਾਣਾ", "Lunch with Sam": "ਸੈਮ ਨਾਲ ਲੰਚ", "Poke bowl": "ਪੋਕ ਬਾਊਲ",
            "Sandwich": "ਸੈਂਡਵਿਚ", "Whole Foods": "ਸੁਪਰਮਾਰਕੀਟ", "Trader Joe's": "ਹਫ਼ਤੇ ਦੀ ਖਰੀਦਦਾਰੀ",
            "Costco": "ਥੋਕ ਖਰੀਦਦਾਰੀ", "Farmers market": "ਕਿਸਾਨ ਮੰਡੀ", "Metro card": "ਮੈਟਰੋ ਕਾਰਡ",
            "Lyft": "ਟੈਕਸੀ", "Parking": "ਪਾਰਕਿੰਗ", "New sneakers": "ਨਵੇਂ ਸਨੀਕਰ",
            "Desk lamp": "ਡੈਸਕ ਲੈਂਪ", "Cinema": "ਸਿਨੇਮਾ", "Concert tickets": "ਕੰਸਰਟ ਟਿਕਟਾਂ",
            "Bowling": "ਬੌਲਿੰਗ", "Museum": "ਅਜਾਇਬ ਘਰ", "Pharmacy": "ਦਵਾਈਆਂ ਦੀ ਦੁਕਾਨ",
            "Dentist": "ਦੰਦਾਂ ਦਾ ਡਾਕਟਰ", "Vitamins": "ਵਿਟਾਮਿਨ", "Electricity": "ਬਿਜਲੀ",
            "Phone plan": "ਫ਼ੋਨ ਪਲਾਨ", "Logo design": "ਲੋਗੋ ਡਿਜ਼ਾਈਨ", "Ramen": "ਰਾਮੇਨ",
            "Bakery": "ਬੇਕਰੀ", "Dinner, split 3 ways": "ਰਾਤ ਦਾ ਖਾਣਾ, 3 ਹਿੱਸਿਆਂ ਵਿੱਚ", "Card": "ਕਾਰਡ",
            "Cash": "ਨਕਦ", "Savings": "ਬੱਚਤ", "ATM": "ਏਟੀਐਮ",
            "Checking": "ਚਾਲੂ ਖਾਤਾ", "Emergency Fund": "ਐਮਰਜੈਂਸੀ ਫੰਡ", "Travel": "ਯਾਤਰਾ",
            "Investments": "ਨਿਵੇਸ਼",
        ],
        "pl": [
            "Food": "Jedzenie", "Groceries": "Zakupy spożywcze", "Transport": "Transport",
            "Coffee": "Kawa", "Shopping": "Zakupy", "Entertainment": "Rozrywka",
            "Bills": "Rachunki", "Health": "Zdrowie", "Salary": "Wypłata",
            "Freelance": "Freelance", "Blue Bottle": "Kawiarnia", "Flat white": "Flat white",
            "Oat latte": "Latte owsiane", "Cold brew": "Cold brew", "Dinner – Ramen": "Kolacja – ramen",
            "Thai with Mia": "Tajskie z Mią", "Pizza night": "Wieczór z pizzą", "Sushi": "Sushi",
            "Lunch": "Obiad", "Lunch with Sam": "Obiad z Samem", "Poke bowl": "Poke bowl",
            "Sandwich": "Kanapka", "Whole Foods": "Supermarket", "Trader Joe's": "Zakupy na tydzień",
            "Costco": "Duże zakupy", "Farmers market": "Targ", "Metro card": "Bilet na metro",
            "Lyft": "Taxi", "Parking": "Parking", "New sneakers": "Nowe sneakersy",
            "Desk lamp": "Lampka na biurko", "Cinema": "Kino", "Concert tickets": "Bilety na koncert",
            "Bowling": "Bowling", "Museum": "Muzeum", "Pharmacy": "Apteka",
            "Dentist": "Dentysta", "Vitamins": "Witaminy", "Electricity": "Prąd",
            "Phone plan": "Abonament telefoniczny", "Logo design": "Projekt logo", "Ramen": "Ramen",
            "Bakery": "Piekarnia", "Dinner, split 3 ways": "Kolacja, podział na 3", "Card": "Karta",
            "Cash": "Gotówka", "Savings": "Oszczędności", "ATM": "Bankomat",
            "Checking": "Konto", "Emergency Fund": "Fundusz awaryjny", "Travel": "Podróże",
            "Investments": "Inwestycje",
        ],
        "pt-PT": [
            "Food": "Comida", "Groceries": "Mercearia", "Transport": "Transportes",
            "Coffee": "Café", "Shopping": "Compras", "Entertainment": "Lazer",
            "Bills": "Contas", "Health": "Saúde", "Salary": "Salário",
            "Freelance": "Freelance", "Blue Bottle": "Cafetaria", "Flat white": "Flat white",
            "Oat latte": "Latte de aveia", "Cold brew": "Cold brew", "Dinner – Ramen": "Jantar – Ramen",
            "Thai with Mia": "Tailandês com a Mia", "Pizza night": "Noite de pizza", "Sushi": "Sushi",
            "Lunch": "Almoço", "Lunch with Sam": "Almoço com o Sam", "Poke bowl": "Poke bowl",
            "Sandwich": "Sandes", "Whole Foods": "Supermercado", "Trader Joe's": "Compras da semana",
            "Costco": "Compras grandes", "Farmers market": "Mercado", "Metro card": "Passe de metro",
            "Lyft": "Táxi", "Parking": "Estacionamento", "New sneakers": "Sapatilhas novas",
            "Desk lamp": "Candeeiro de secretária", "Cinema": "Cinema", "Concert tickets": "Bilhetes de concerto",
            "Bowling": "Bowling", "Museum": "Museu", "Pharmacy": "Farmácia",
            "Dentist": "Dentista", "Vitamins": "Vitaminas", "Electricity": "Eletricidade",
            "Phone plan": "Tarifário móvel", "Logo design": "Design de logótipo", "Ramen": "Ramen",
            "Bakery": "Pastelaria", "Dinner, split 3 ways": "Jantar, dividido por 3", "Card": "Cartão",
            "Cash": "Dinheiro", "Savings": "Poupanças", "ATM": "Multibanco",
            "Checking": "Conta à ordem", "Emergency Fund": "Fundo de emergência", "Travel": "Viagens",
            "Investments": "Investimentos",
        ],
        "ro": [
            "Food": "Mâncare", "Groceries": "Alimente", "Transport": "Transport",
            "Coffee": "Cafea", "Shopping": "Cumpărături", "Entertainment": "Divertisment",
            "Bills": "Facturi", "Health": "Sănătate", "Salary": "Salariu",
            "Freelance": "Freelance", "Blue Bottle": "Cafenea", "Flat white": "Flat white",
            "Oat latte": "Latte cu ovăz", "Cold brew": "Cold brew", "Dinner – Ramen": "Cină – Ramen",
            "Thai with Mia": "Thailandez cu Mia", "Pizza night": "Seară de pizza", "Sushi": "Sushi",
            "Lunch": "Prânz", "Lunch with Sam": "Prânz cu Sam", "Poke bowl": "Poke bowl",
            "Sandwich": "Sandviș", "Whole Foods": "Supermarket", "Trader Joe's": "Cumpărături săptămânale",
            "Costco": "Cumpărături mari", "Farmers market": "Piață", "Metro card": "Card de metrou",
            "Lyft": "Taxi", "Parking": "Parcare", "New sneakers": "Adidași noi",
            "Desk lamp": "Lampă de birou", "Cinema": "Cinema", "Concert tickets": "Bilete la concert",
            "Bowling": "Bowling", "Museum": "Muzeu", "Pharmacy": "Farmacie",
            "Dentist": "Stomatolog", "Vitamins": "Vitamine", "Electricity": "Electricitate",
            "Phone plan": "Abonament de telefon", "Logo design": "Design de logo", "Ramen": "Ramen",
            "Bakery": "Brutărie", "Dinner, split 3 ways": "Cină, împărțită la 3", "Card": "Card",
            "Cash": "Numerar", "Savings": "Economii", "ATM": "Bancomat",
            "Checking": "Cont curent", "Emergency Fund": "Fond de urgență", "Travel": "Călătorii",
            "Investments": "Investiții",
        ],
        "sk": [
            "Food": "Jedlo", "Groceries": "Potraviny", "Transport": "Doprava",
            "Coffee": "Káva", "Shopping": "Nákupy", "Entertainment": "Zábava",
            "Bills": "Účty", "Health": "Zdravie", "Salary": "Plat",
            "Freelance": "Freelance", "Blue Bottle": "Kaviareň", "Flat white": "Flat white",
            "Oat latte": "Ovsené latte", "Cold brew": "Cold brew", "Dinner – Ramen": "Večera – ramen",
            "Thai with Mia": "Thajské s Míou", "Pizza night": "Pizza večer", "Sushi": "Sushi",
            "Lunch": "Obed", "Lunch with Sam": "Obed so Samom", "Poke bowl": "Poke bowl",
            "Sandwich": "Sendvič", "Whole Foods": "Supermarket", "Trader Joe's": "Týždenný nákup",
            "Costco": "Veľký nákup", "Farmers market": "Farmársky trh", "Metro card": "Lístok na metro",
            "Lyft": "Taxi", "Parking": "Parkovanie", "New sneakers": "Nové tenisky",
            "Desk lamp": "Stolová lampa", "Cinema": "Kino", "Concert tickets": "Lístky na koncert",
            "Bowling": "Bowling", "Museum": "Múzeum", "Pharmacy": "Lekáreň",
            "Dentist": "Zubár", "Vitamins": "Vitamíny", "Electricity": "Elektrina",
            "Phone plan": "Mobilný paušál", "Logo design": "Dizajn loga", "Ramen": "Ramen",
            "Bakery": "Pekáreň", "Dinner, split 3 ways": "Večera, rozdelená na 3", "Card": "Karta",
            "Cash": "Hotovosť", "Savings": "Úspory", "ATM": "Bankomat",
            "Checking": "Bežný účet", "Emergency Fund": "Rezerva", "Travel": "Cestovanie",
            "Investments": "Investície",
        ],
        "sl": [
            "Food": "Hrana", "Groceries": "Živila", "Transport": "Prevoz",
            "Coffee": "Kava", "Shopping": "Nakupi", "Entertainment": "Zabava",
            "Bills": "Računi", "Health": "Zdravje", "Salary": "Plača",
            "Freelance": "Freelance", "Blue Bottle": "Kavarna", "Flat white": "Flat white",
            "Oat latte": "Latte z ovsenim mlekom", "Cold brew": "Cold brew", "Dinner – Ramen": "Večerja – ramen",
            "Thai with Mia": "Tajsko z Mio", "Pizza night": "Pizza večer", "Sushi": "Suši",
            "Lunch": "Kosilo", "Lunch with Sam": "Kosilo s Samom", "Poke bowl": "Poke bowl",
            "Sandwich": "Sendvič", "Whole Foods": "Supermarket", "Trader Joe's": "Tedenski nakup",
            "Costco": "Veliki nakup", "Farmers market": "Tržnica", "Metro card": "Vozovnica za metro",
            "Lyft": "Taksi", "Parking": "Parkiranje", "New sneakers": "Nove superge",
            "Desk lamp": "Namizna svetilka", "Cinema": "Kino", "Concert tickets": "Vstopnice za koncert",
            "Bowling": "Bowling", "Museum": "Muzej", "Pharmacy": "Lekarna",
            "Dentist": "Zobozdravnik", "Vitamins": "Vitamini", "Electricity": "Elektrika",
            "Phone plan": "Mobilni paket", "Logo design": "Oblikovanje logotipa", "Ramen": "Ramen",
            "Bakery": "Pekarna", "Dinner, split 3 ways": "Večerja, razdeljena na 3", "Card": "Kartica",
            "Cash": "Gotovina", "Savings": "Prihranki", "ATM": "Bankomat",
            "Checking": "Tekoči račun", "Emergency Fund": "Rezerva", "Travel": "Potovanja",
            "Investments": "Naložbe",
        ],
        "sv": [
            "Food": "Mat", "Groceries": "Matvaror", "Transport": "Transport",
            "Coffee": "Kaffe", "Shopping": "Shopping", "Entertainment": "Nöje",
            "Bills": "Räkningar", "Health": "Hälsa", "Salary": "Lön",
            "Freelance": "Frilans", "Blue Bottle": "Kafé", "Flat white": "Flat white",
            "Oat latte": "Havrelatte", "Cold brew": "Cold brew", "Dinner – Ramen": "Middag – ramen",
            "Thai with Mia": "Thai med Mia", "Pizza night": "Pizzakväll", "Sushi": "Sushi",
            "Lunch": "Lunch", "Lunch with Sam": "Lunch med Sam", "Poke bowl": "Poke bowl",
            "Sandwich": "Smörgås", "Whole Foods": "Mataffär", "Trader Joe's": "Veckohandling",
            "Costco": "Storhandling", "Farmers market": "Bondens marknad", "Metro card": "Tunnelbanebiljett",
            "Lyft": "Taxi", "Parking": "Parkering", "New sneakers": "Nya sneakers",
            "Desk lamp": "Skrivbordslampa", "Cinema": "Bio", "Concert tickets": "Konsertbiljetter",
            "Bowling": "Bowling", "Museum": "Museum", "Pharmacy": "Apotek",
            "Dentist": "Tandläkare", "Vitamins": "Vitaminer", "Electricity": "El",
            "Phone plan": "Mobilabonnemang", "Logo design": "Logotypdesign", "Ramen": "Ramen",
            "Bakery": "Bageri", "Dinner, split 3 ways": "Middag, delad på 3", "Card": "Kort",
            "Cash": "Kontanter", "Savings": "Sparande", "ATM": "Bankomat",
            "Checking": "Lönekonto", "Emergency Fund": "Buffert", "Travel": "Resor",
            "Investments": "Investeringar",
        ],
        "ta": [
            "Food": "உணவு", "Groceries": "மளிகை", "Transport": "போக்குவரத்து",
            "Coffee": "காபி", "Shopping": "ஷாப்பிங்", "Entertainment": "பொழுதுபோக்கு",
            "Bills": "கட்டணங்கள்", "Health": "ஆரோக்கியம்", "Salary": "சம்பளம்",
            "Freelance": "ஃப்ரீலான்ஸ்", "Blue Bottle": "கஃபே", "Flat white": "ஃபிளாட் வைட்",
            "Oat latte": "ஓட் லாட்டே", "Cold brew": "கோல்டு புரூ", "Dinner – Ramen": "இரவு உணவு – ராமென்",
            "Thai with Mia": "மியாவுடன் தாய்", "Pizza night": "பீட்சா இரவு", "Sushi": "சுஷி",
            "Lunch": "மதிய உணவு", "Lunch with Sam": "சாமுடன் மதிய உணவு", "Poke bowl": "போக் பவுல்",
            "Sandwich": "சாண்ட்விச்", "Whole Foods": "சூப்பர் மார்க்கெட்", "Trader Joe's": "வார மளிகை",
            "Costco": "மொத்த கொள்முதல்", "Farmers market": "உழவர் சந்தை", "Metro card": "மெட்ரோ கார்டு",
            "Lyft": "டாக்ஸி", "Parking": "வாகன நிறுத்தம்", "New sneakers": "புதிய ஸ்னீக்கர்ஸ்",
            "Desk lamp": "மேசை விளக்கு", "Cinema": "திரையரங்கம்", "Concert tickets": "இசை நிகழ்ச்சி டிக்கெட்",
            "Bowling": "பௌலிங்", "Museum": "அருங்காட்சியகம்", "Pharmacy": "மருந்தகம்",
            "Dentist": "பல் மருத்துவர்", "Vitamins": "வைட்டமின்கள்", "Electricity": "மின்சாரம்",
            "Phone plan": "போன் பிளான்", "Logo design": "லோகோ வடிவமைப்பு", "Ramen": "ராமென்",
            "Bakery": "பேக்கரி", "Dinner, split 3 ways": "இரவு உணவு, 3 பேருக்குப் பிரிப்பு", "Card": "கார்டு",
            "Cash": "ரொக்கம்", "Savings": "சேமிப்பு", "ATM": "ஏடிஎம்",
            "Checking": "நடப்புக் கணக்கு", "Emergency Fund": "அவசர நிதி", "Travel": "பயணம்",
            "Investments": "முதலீடுகள்",
        ],
        "te": [
            "Food": "ఆహారం", "Groceries": "కిరాణా", "Transport": "రవాణా",
            "Coffee": "కాఫీ", "Shopping": "షాపింగ్", "Entertainment": "వినోదం",
            "Bills": "బిల్లులు", "Health": "ఆరోగ్యం", "Salary": "జీతం",
            "Freelance": "ఫ్రీలాన్స్", "Blue Bottle": "కేఫ్", "Flat white": "ఫ్లాట్ వైట్",
            "Oat latte": "ఓట్ లాటే", "Cold brew": "కోల్డ్ బ్రూ", "Dinner – Ramen": "రాత్రి భోజనం – రామెన్",
            "Thai with Mia": "మియాతో థాయ్", "Pizza night": "పిజ్జా నైట్", "Sushi": "సుషి",
            "Lunch": "మధ్యాహ్న భోజనం", "Lunch with Sam": "శామ్‌తో లంచ్", "Poke bowl": "పోక్ బౌల్",
            "Sandwich": "శాండ్‌విచ్", "Whole Foods": "సూపర్ మార్కెట్", "Trader Joe's": "వారపు కిరాణా",
            "Costco": "టోకు కొనుగోలు", "Farmers market": "రైతు బజార్", "Metro card": "మెట్రో కార్డ్",
            "Lyft": "టాక్సీ", "Parking": "పార్కింగ్", "New sneakers": "కొత్త స్నీకర్లు",
            "Desk lamp": "డెస్క్ లైట్", "Cinema": "సినిమా", "Concert tickets": "కచేరీ టికెట్లు",
            "Bowling": "బౌలింగ్", "Museum": "మ్యూజియం", "Pharmacy": "ఫార్మసీ",
            "Dentist": "దంత వైద్యుడు", "Vitamins": "విటమిన్లు", "Electricity": "విద్యుత్",
            "Phone plan": "ఫోన్ ప్లాన్", "Logo design": "లోగో డిజైన్", "Ramen": "రామెన్",
            "Bakery": "బేకరీ", "Dinner, split 3 ways": "రాత్రి భోజనం, 3 భాగాలు", "Card": "కార్డ్",
            "Cash": "నగదు", "Savings": "పొదుపు", "ATM": "ఏటీఎం",
            "Checking": "కరెంట్ ఖాతా", "Emergency Fund": "అత్యవసర నిధి", "Travel": "ప్రయాణం",
            "Investments": "పెట్టుబడులు",
        ],
        "th": [
            "Food": "อาหาร", "Groceries": "ของชำ", "Transport": "การเดินทาง",
            "Coffee": "กาแฟ", "Shopping": "ช้อปปิ้ง", "Entertainment": "บันเทิง",
            "Bills": "ค่าใช้จ่ายประจำ", "Health": "สุขภาพ", "Salary": "เงินเดือน",
            "Freelance": "ฟรีแลนซ์", "Blue Bottle": "ร้านกาแฟ", "Flat white": "แฟลตไวท์",
            "Oat latte": "ลาเต้โอ๊ต", "Cold brew": "โคลด์บรูว์", "Dinner – Ramen": "มื้อเย็น – ราเมน",
            "Thai with Mia": "มื้อเย็นกับมีอา", "Pizza night": "คืนพิซซ่า", "Sushi": "ซูชิ",
            "Lunch": "มื้อกลางวัน", "Lunch with Sam": "มื้อกลางวันกับแซม", "Poke bowl": "โปเกะโบวล์",
            "Sandwich": "แซนด์วิช", "Whole Foods": "ซูเปอร์มาร์เก็ต", "Trader Joe's": "ซื้อของประจำสัปดาห์",
            "Costco": "ซื้อของตุน", "Farmers market": "ตลาดสด", "Metro card": "ตั๋วรถไฟฟ้า",
            "Lyft": "แท็กซี่", "Parking": "ค่าจอดรถ", "New sneakers": "รองเท้าผ้าใบคู่ใหม่",
            "Desk lamp": "โคมไฟตั้งโต๊ะ", "Cinema": "โรงหนัง", "Concert tickets": "บัตรคอนเสิร์ต",
            "Bowling": "โบว์ลิ่ง", "Museum": "พิพิธภัณฑ์", "Pharmacy": "ร้านขายยา",
            "Dentist": "ทันตแพทย์", "Vitamins": "วิตามิน", "Electricity": "ค่าไฟ",
            "Phone plan": "ค่าโทรศัพท์", "Logo design": "ออกแบบโลโก้", "Ramen": "ราเมน",
            "Bakery": "ร้านเบเกอรี่", "Dinner, split 3 ways": "มื้อเย็น หารสาม", "Card": "บัตร",
            "Cash": "เงินสด", "Savings": "เงินออม", "ATM": "ตู้ ATM",
            "Checking": "บัญชีกระแสรายวัน", "Emergency Fund": "เงินสำรองฉุกเฉิน", "Travel": "ท่องเที่ยว",
            "Investments": "การลงทุน",
        ],
        "uk": [
            "Food": "Їжа", "Groceries": "Продукти", "Transport": "Транспорт",
            "Coffee": "Кава", "Shopping": "Покупки", "Entertainment": "Розваги",
            "Bills": "Рахунки", "Health": "Здоров’я", "Salary": "Зарплата",
            "Freelance": "Фріланс", "Blue Bottle": "Кав’ярня", "Flat white": "Флет вайт",
            "Oat latte": "Лате на вівсяному", "Cold brew": "Колд брю", "Dinner – Ramen": "Вечеря – рамен",
            "Thai with Mia": "Тайська кухня з Мією", "Pizza night": "Вечір піци", "Sushi": "Суші",
            "Lunch": "Обід", "Lunch with Sam": "Обід із Семом", "Poke bowl": "Поке",
            "Sandwich": "Сендвіч", "Whole Foods": "Супермаркет", "Trader Joe's": "Продукти на тиждень",
            "Costco": "Закупівля впрок", "Farmers market": "Ринок", "Metro card": "Квиток на метро",
            "Lyft": "Таксі", "Parking": "Парковка", "New sneakers": "Нові кросівки",
            "Desk lamp": "Настільна лампа", "Cinema": "Кіно", "Concert tickets": "Квитки на концерт",
            "Bowling": "Боулінг", "Museum": "Музей", "Pharmacy": "Аптека",
            "Dentist": "Стоматолог", "Vitamins": "Вітаміни", "Electricity": "Електрика",
            "Phone plan": "Мобільний зв’язок", "Logo design": "Дизайн логотипа", "Ramen": "Рамен",
            "Bakery": "Пекарня", "Dinner, split 3 ways": "Вечеря, ділимо на 3", "Card": "Картка",
            "Cash": "Готівка", "Savings": "Заощадження", "ATM": "Банкомат",
            "Checking": "Поточний", "Emergency Fund": "Резерв", "Travel": "Подорожі",
            "Investments": "Інвестиції",
        ],
        "ur": [
            "Food": "کھانا", "Groceries": "گروسری", "Transport": "ٹرانسپورٹ",
            "Coffee": "کافی", "Shopping": "خریداری", "Entertainment": "تفریح",
            "Bills": "بل", "Health": "صحت", "Salary": "تنخواہ",
            "Freelance": "فری لانس", "Blue Bottle": "کیفے", "Flat white": "فلیٹ وائٹ",
            "Oat latte": "اوٹ لاتے", "Cold brew": "کولڈ برو", "Dinner – Ramen": "رات کا کھانا – رامین",
            "Thai with Mia": "میا کے ساتھ تھائی", "Pizza night": "پیزا نائٹ", "Sushi": "سوشی",
            "Lunch": "دوپہر کا کھانا", "Lunch with Sam": "سیم کے ساتھ لنچ", "Poke bowl": "پوک باؤل",
            "Sandwich": "سینڈوچ", "Whole Foods": "سپر مارکیٹ", "Trader Joe's": "ہفتہ وار خریداری",
            "Costco": "تھوک خریداری", "Farmers market": "کسان بازار", "Metro card": "میٹرو کارڈ",
            "Lyft": "ٹیکسی", "Parking": "پارکنگ", "New sneakers": "نئے اسنیکرز",
            "Desk lamp": "ڈیسک لیمپ", "Cinema": "سنیما", "Concert tickets": "کنسرٹ ٹکٹ",
            "Bowling": "باؤلنگ", "Museum": "عجائب گھر", "Pharmacy": "میڈیکل اسٹور",
            "Dentist": "دانتوں کا ڈاکٹر", "Vitamins": "وٹامنز", "Electricity": "بجلی",
            "Phone plan": "فون پلان", "Logo design": "لوگو ڈیزائن", "Ramen": "رامین",
            "Bakery": "بیکری", "Dinner, split 3 ways": "رات کا کھانا، 3 میں تقسیم", "Card": "کارڈ",
            "Cash": "نقد", "Savings": "بچت", "ATM": "اے ٹی ایم",
            "Checking": "کرنٹ اکاؤنٹ", "Emergency Fund": "ایمرجنسی فنڈ", "Travel": "سفر",
            "Investments": "سرمایہ کاری",
        ],
        "vi": [
            "Food": "Ăn uống", "Groceries": "Đi chợ", "Transport": "Di chuyển",
            "Coffee": "Cà phê", "Shopping": "Mua sắm", "Entertainment": "Giải trí",
            "Bills": "Hóa đơn", "Health": "Sức khỏe", "Salary": "Lương",
            "Freelance": "Làm tự do", "Blue Bottle": "Quán cà phê", "Flat white": "Flat white",
            "Oat latte": "Latte sữa yến mạch", "Cold brew": "Cold brew", "Dinner – Ramen": "Bữa tối – Ramen",
            "Thai with Mia": "Món Thái với Mia", "Pizza night": "Tối pizza", "Sushi": "Sushi",
            "Lunch": "Bữa trưa", "Lunch with Sam": "Ăn trưa với Sam", "Poke bowl": "Poke bowl",
            "Sandwich": "Bánh mì kẹp", "Whole Foods": "Siêu thị", "Trader Joe's": "Đi chợ tuần",
            "Costco": "Mua sỉ", "Farmers market": "Chợ nông sản", "Metro card": "Vé tàu điện",
            "Lyft": "Taxi", "Parking": "Gửi xe", "New sneakers": "Giày thể thao mới",
            "Desk lamp": "Đèn bàn", "Cinema": "Rạp phim", "Concert tickets": "Vé hòa nhạc",
            "Bowling": "Bowling", "Museum": "Bảo tàng", "Pharmacy": "Hiệu thuốc",
            "Dentist": "Nha sĩ", "Vitamins": "Vitamin", "Electricity": "Tiền điện",
            "Phone plan": "Gói cước điện thoại", "Logo design": "Thiết kế logo", "Ramen": "Ramen",
            "Bakery": "Tiệm bánh", "Dinner, split 3 ways": "Bữa tối, chia 3", "Card": "Thẻ",
            "Cash": "Tiền mặt", "Savings": "Tiết kiệm", "ATM": "ATM",
            "Checking": "Tài khoản chính", "Emergency Fund": "Quỹ khẩn cấp", "Travel": "Du lịch",
            "Investments": "Đầu tư",
        ],
        "de": [
            "Dinner, split 3 ways": "Abendessen, geteilt durch 3", "Card": "Karte", "Cash": "Bargeld",
            "Savings": "Sparen", "ATM": "Geldautomat", "Checking": "Girokonto",
            "Emergency Fund": "Notgroschen", "Travel": "Reisen", "Investments": "Geldanlage",
        ],
        "es": [
            "Dinner, split 3 ways": "Cena, entre 3", "Card": "Tarjeta", "Cash": "Efectivo",
            "Savings": "Ahorros", "ATM": "Cajero", "Checking": "Cuenta corriente",
            "Emergency Fund": "Fondo de emergencia", "Travel": "Viajes", "Investments": "Inversiones",
        ],
        "fr": [
            "Dinner, split 3 ways": "Dîner, divisé en 3", "Card": "Carte", "Cash": "Espèces",
            "Savings": "Épargne", "ATM": "Distributeur", "Checking": "Compte courant",
            "Emergency Fund": "Fonds d'urgence", "Travel": "Voyages", "Investments": "Placements",
        ],
        "it": [
            "Dinner, split 3 ways": "Cena, divisa in 3", "Card": "Carta", "Cash": "Contanti",
            "Savings": "Risparmi", "ATM": "Bancomat", "Checking": "Conto corrente",
            "Emergency Fund": "Fondo emergenze", "Travel": "Viaggi", "Investments": "Investimenti",
        ],
        "ja": [
            "Dinner, split 3 ways": "夕食、3人で割り勘", "Card": "カード", "Cash": "現金",
            "Savings": "貯金", "ATM": "ATM", "Checking": "普通口座",
            "Emergency Fund": "緊急資金", "Travel": "旅行", "Investments": "投資",
        ],
        "ko": [
            "Dinner, split 3 ways": "저녁, 3명이 나눔", "Card": "카드", "Cash": "현금",
            "Savings": "저축", "ATM": "ATM", "Checking": "입출금",
            "Emergency Fund": "비상금", "Travel": "여행", "Investments": "투자",
        ],
        "nl": [
            "Dinner, split 3 ways": "Diner, gedeeld door 3", "Card": "Pinpas", "Cash": "Contant",
            "Savings": "Spaargeld", "ATM": "Pinautomaat", "Checking": "Betaalrekening",
            "Emergency Fund": "Noodfonds", "Travel": "Reizen", "Investments": "Beleggen",
        ],
        "pt-BR": [
            "Dinner, split 3 ways": "Jantar, dividido por 3", "Card": "Cartão", "Cash": "Dinheiro",
            "Savings": "Poupança", "ATM": "Caixa eletrônico", "Checking": "Conta corrente",
            "Emergency Fund": "Reserva de emergência", "Travel": "Viagem", "Investments": "Investimentos",
        ],
        "ru": [
            "Dinner, split 3 ways": "Ужин, делим на 3", "Card": "Карта", "Cash": "Наличные",
            "Savings": "Накопления", "ATM": "Банкомат", "Checking": "Текущий счёт",
            "Emergency Fund": "Резерв", "Travel": "Путешествия", "Investments": "Инвестиции",
        ],
        "tr": [
            "Dinner, split 3 ways": "Akşam yemeği, 3’e bölündü", "Card": "Kart", "Cash": "Nakit",
            "Savings": "Birikim", "ATM": "ATM", "Checking": "Vadesiz",
            "Emergency Fund": "Acil durum", "Travel": "Seyahat", "Investments": "Yatırım",
        ],
        "zh-Hans": [
            "Dinner, split 3 ways": "晚餐，三人分摊", "Card": "银行卡", "Cash": "现金",
            "Savings": "储蓄", "ATM": "ATM", "Checking": "活期",
            "Emergency Fund": "应急金", "Travel": "旅行", "Investments": "投资",
        ],
        "zh-Hant": [
            "Dinner, split 3 ways": "晚餐，三人分攤", "Card": "信用卡", "Cash": "現金",
            "Savings": "儲蓄", "ATM": "ATM", "Checking": "活期帳戶",
            "Emergency Fund": "緊急預備金", "Travel": "旅遊", "Investments": "投資",
        ],
    ]
}

private struct DemoRandom {
    var state: UInt64

    mutating func next() -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double(state >> 11) / Double(1 << 53)
    }

    mutating func chance(_ probability: Double) -> Bool {
        next() < probability
    }

    mutating func amount(_ range: ClosedRange<Double>) -> Double {
        ((range.lowerBound + (range.upperBound - range.lowerBound) * next()) * 20).rounded() / 20
    }

    mutating func pick<T>(_ items: [T]) -> T {
        items[min(items.count - 1, Int(next() * Double(items.count)))]
    }
}

extension DataController {
    func seedDemoData(_ dataset: DemoDataset) {
        let context = container.viewContext
        let calendar = Calendar.current
        let now = Date.now
        var order: Int64 = 0

        // `-demoColourScheme 1|2` shows the demo in light or dark, for screenshots. Without it, the system's.
        let demoArguments = ProcessInfo.processInfo.arguments
        let scheme = demoArguments.firstIndex(of: "-demoColourScheme").flatMap { $0 + 1 < demoArguments.count ? Int(demoArguments[$0 + 1]) : nil } ?? 0
        UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.set(scheme, forKey: "colourScheme")
        // `-demoBalances` opens the log header in Balances mode (4), with a card for each account. Without it, Net Total (1).
        UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.set(demoArguments.contains("-demoBalances") ? 4 : 1, forKey: "logInsightsType")

        if let currencyCode = DemoLocale.currencyCode {
            UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.set(currencyCode, forKey: "currency")
        }

        func category(_ name: String, _ emoji: String, _ colour: String, income: Bool = false) -> Category {
            let category = Category(context: context)
            category.id = UUID()
            category.name = DemoLocale.text(name)
            category.emoji = emoji
            category.colour = colour
            category.income = income
            category.order = order
            category.dateCreated = now
            order += 1
            return category
        }

        func add(_ note: String, _ category: Category, _ amount: Double, currencyCode: String? = nil, daysAgo: Int, hour: Int, minute: Int = 0) {
            let day = calendar.date(byAdding: .day, value: -daysAgo, to: calendar.startOfDay(for: now)) ?? now
            var date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
            if date > now {
                date = now.addingTimeInterval(-600)
            }

            let transaction = Transaction(context: context)
            transaction.id = UUID()
            transaction.note = DemoLocale.text(note)
            transaction.category = category
            transaction.income = category.income
            transaction.amount = DemoLocale.amount(amount)
            transaction.currencyCode = currencyCode
            transaction.date = date
            transaction.day = calendar.startOfDay(for: date)
            transaction.month = calendar.date(from: calendar.dateComponents([.year, .month], from: date))
        }

        switch dataset {
        case .empty:
            return
        case .minimal:
            let food = category("Food", "🍜", "#EC7A58")
            _ = category("Transport", "🚇", "#279AF4")
            _ = category("Salary", "💼", "#5FAF9F", income: true)
            add("Lunch with Sam", food, 14.5, daysAgo: 0, hour: 12, minute: 30)
            add("Ramen", food, 18.2, daysAgo: 1, hour: 19, minute: 45)
            add("Bakery", food, 6.8, daysAgo: 2, hour: 8, minute: 15)

            // `-demoRepeat` adds a loan paid every four weeks, last two days ago, with six payments left.
            if ProcessInfo.processInfo.arguments.contains("-demoRepeat") {
                add("Car loan", food, 250, daysAgo: 58, hour: 0)
                let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
                request.predicate = NSPredicate(format: "note == %@", DemoLocale.text("Car loan"))
                if let loan = results(for: request).first {
                    let last = calendar.date(byAdding: .day, value: 28 * 6 - 2, to: now) ?? now
                    loan.setRecurrence(type: 2, every: 4, end: Recurrence.end(on: last))
                    updateRecurringTransaction(transaction: loan)
                }
            }

        case .varied:
            let food = category("Food", "🍜", "#EC7A58")
            let groceries = category("Groceries", "🛒", "#5FAF9F")
            let transport = category("Transport", "🚇", "#279AF4")
            let coffee = category("Coffee", "☕", "#C38D5D")
            let shopping = category("Shopping", "🛍️", "#C56AF7")
            let fun = category("Entertainment", "🎬", "#ED80A2")
            let bills = category("Bills", "💡", "#F3BF56")
            let health = category("Health", "💊", "#E34D63")
            let salary = category("Salary", "💼", "#5FAF9F", income: true)
            let freelance = category("Freelance", "🎨", "#61C7FA", income: true)

            var random = DemoRandom(state: 42)

            for daysAgo in (0 ... 110).reversed() {
                let day = calendar.date(byAdding: .day, value: -daysAgo, to: now) ?? now
                let weekday = calendar.component(.weekday, from: day)
                let weekend = weekday == 1 || weekday == 7
                let dayOfMonth = calendar.component(.day, from: day)
                // Some weeks are busier than others so the charts have shape.
                let busy = (daysAgo / 7) % 3 == 0 ? 1.5 : 1.0

                if !weekend && random.chance(0.32) {
                    add(random.pick(["Blue Bottle", "Flat white", "Oat latte", "Cold brew"]), coffee, random.amount(4.5 ... 6.8), daysAgo: daysAgo, hour: 8, minute: 20)
                }
                if random.chance(0.34 * busy) {
                    let dinner = weekend || random.chance(0.4)
                    add(random.pick(dinner ? ["Dinner – Ramen", "Thai with Mia", "Pizza night", "Sushi"] : ["Lunch", "Lunch with Sam", "Poke bowl", "Sandwich"]), food, random.amount(dinner ? 22 ... 64 : 9 ... 19), daysAgo: daysAgo, hour: dinner ? 19 : 12, minute: 40)
                }
                if (weekday == 1 || weekday == 4) && random.chance(0.7) {
                    add(random.pick(["Whole Foods", "Trader Joe's", "Costco", "Farmers market"]), groceries, random.amount(28 ... 135), daysAgo: daysAgo, hour: 17, minute: 10)
                }
                if random.chance(0.22 * busy) {
                    add(random.pick(["Uber", "Metro card", "Lyft", "Parking"]), transport, random.amount(3 ... 26), daysAgo: daysAgo, hour: 9, minute: 5)
                }
                if random.chance(0.05 * busy) {
                    add(random.pick(["New sneakers", "Uniqlo", "Amazon", "Desk lamp"]), shopping, random.amount(24 ... 160), daysAgo: daysAgo, hour: 15)
                }
                if weekend && random.chance(0.25) {
                    add(random.pick(["Cinema", "Concert tickets", "Bowling", "Museum"]), fun, random.amount(14 ... 72), daysAgo: daysAgo, hour: 20)
                }
                if random.chance(0.025) {
                    add(random.pick(["Pharmacy", "Dentist", "Vitamins"]), health, random.amount(12 ... 95), daysAgo: daysAgo, hour: 11)
                }
                if dayOfMonth == 3 {
                    add("Electricity", bills, random.amount(68 ... 128), daysAgo: daysAgo, hour: 10)
                }
                if dayOfMonth == 12 {
                    add("Phone plan", bills, 45, daysAgo: daysAgo, hour: 10)
                }
                if dayOfMonth == 1 {
                    add("Salary", salary, 4200, daysAgo: daysAgo, hour: 9)
                }
                if daysAgo == 40 || daysAgo == 9 {
                    add("Logo design", freelance, daysAgo == 40 ? 650 : 380, daysAgo: daysAgo, hour: 16)
                }
            }

            let firstOfMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
            let streaming = Transaction(context: context)
            streaming.id = UUID()
            streaming.note = DemoLocale.text("Netflix")
            streaming.category = fun
            streaming.amount = DemoLocale.amount(15.49)
            streaming.date = calendar.date(byAdding: .month, value: -3, to: calendar.date(byAdding: .day, value: 6, to: firstOfMonth) ?? now)
            streaming.day = calendar.startOfDay(for: streaming.wrappedDate)
            streaming.month = calendar.date(from: calendar.dateComponents([.year, .month], from: streaming.wrappedDate))
            streaming.onceRecurring = true
            streaming.recurringType = 3
            streaming.recurringCoefficient = 1
            updateRecurringTransaction(transaction: streaming)

            // `-demoRecurring` adds a home's worth of bills and subscriptions, for the recurring calendar.
            if ProcessInfo.processInfo.arguments.contains("-demoRecurring") { seedDemoRecurring() }

            // `-demoAccounts none` leaves everything in Main, as for someone updating from before accounts.
            if !ProcessInfo.processInfo.arguments.contains("-demoAccounts") {
                seedDemoAccounts(groceries: groceries, shopping: shopping, coffee: coffee, firstOfMonth: firstOfMonth)
                seedDemoGoals(firstOfMonth: firstOfMonth)
            }
            seedDemoBudgets(food: food, groceries: groceries, coffee: coffee, shopping: shopping, health: health)

            // `-demoGroups` puts Food, Groceries and Coffee in an "Eating & drinking" group with its own budget,
            // for screenshots of category groups. Without it, no groups, as for anyone who never makes one.
            if ProcessInfo.processInfo.arguments.contains("-demoGroups") {
                let editor = CategoryGroupEditor(context: context)
                if let made = try? editor.makeGroup(name: DemoLocale.text("Eating & drinking"), colour: nil, categories: [food, groceries, coffee]) {
                    let month = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
                    _ = editor.makeBudget(for: made.group, amount: DemoLocale.amount(1400), type: 3, startDate: month, accountScope: nil)
                }
            }

            // Groceries all go on the card, so limiting its budget to the card shows the account line
            // without changing what it has spent.
            if let budget = groceries.budget, let card = accounts().first(where: { $0.wrappedName == DemoLocale.text("Card") }) {
                budget.countedAccounts = AccountScope([.account(card)])
            }

            // `-demoTags` tags some of the spending, for screenshots of tags.
            if ProcessInfo.processInfo.arguments.contains("-demoTags") {
                let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
                request.predicate = NSPredicate(format: "income == NO AND transferID == nil AND date <= %@", now as CVarArg)
                // Some share a time, so the amount settles which comes first: every launch then tags the same ones.
                request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false), NSSortDescriptor(key: "amount", ascending: false)]
                for (index, transaction) in results(for: request).prefix(40).enumerated() {
                    let tags = (index % 3 == 1 ? " #japan" : "") + (index % 7 == 4 ? " #gifts" : "") + (index % 11 == 2 ? " #work" : "")
                    transaction.note = transaction.wrappedNote + tags
                }
            }

            // `-demoAdjustment` corrects Main's balance a few minutes ago, for screenshots of balance adjustments.
            if ProcessInfo.processInfo.arguments.contains("-demoAdjustment") {
                let adjustment = Transaction(context: context)
                adjustment.id = UUID()
                adjustment.transferID = adjustment.id
                adjustment.note = ""
                adjustment.amount = DemoLocale.amount(44.5)
                adjustment.income = false
                adjustment.currencyCode = mainCurrency
                // Never upcoming, whatever the time the screenshot is taken.
                setDate(now.addingTimeInterval(-5 * 60), on: adjustment)
            }
        }

        save()
    }

    /// Bills and subscriptions since five months ago, spread over the month with three on the 15th and one tomorrow.
    /// Shared with the Mac's demo.
    func seedDemoRecurring() {
        let context = container.viewContext
        let calendar = Calendar.current
        let now = Date.now
        let known = Dictionary(getAllCategories(income: false).map { ($0.wrappedName, $0) }) { first, _ in first }
        func category(_ name: String, _ emoji: String, _ colour: String) -> Category {
            if let category = known[DemoLocale.text(name)] { return category }
            let category = Category(context: context)
            category.id = UUID()
            category.name = DemoLocale.text(name)
            category.emoji = emoji
            category.colour = colour
            category.order = 99
            category.dateCreated = now
            return category
        }
        let home = category("Home", "🏠", "#279AF4")
        let bills = category("Bills", "💡", "#F3BF56")
        let health = category("Health", "💪", "#5FAF9F")
        let music = category("Music", "🎧", "#C56AF7")
        let phone = category("Phone", "📱", "#EC7A58")
        let tomorrow = calendar.component(.day, from: calendar.date(byAdding: .day, value: 1, to: now) ?? now)
        let charges: [(String, Category, Double, Int)] = [
            ("Parking", home, 180, 1), ("Internet", bills, 59.99, 12), ("Gym", health, 30, 15), ("Spotify", music, 10.99, 15),
            ("iCloud+", phone, 2.99, 15), ("Electricity", bills, 74.20, 21), ("Home insurance", home, 38.50, 26), ("Phone", phone, 25, tomorrow)
        ]
        let start = calendar.date(byAdding: .month, value: -5, to: calendar.dateInterval(of: .month, for: now)?.start ?? now) ?? now
        for (name, category, amount, day) in charges {
            let date = calendar.date(byAdding: .day, value: day - 1, to: start) ?? start
            _ = insertTransaction(note: DemoLocale.text(name), category: category, income: false, amount: DemoLocale.amount(amount), date: date, repeatType: 3)
        }
    }

    /// Groceries and shopping go on a card and coffee is paid in cash; the rest stays in Main. Savings is fed
    /// by a transfer on the 2nd of each month, and cash was topped up this morning, so the log shows a transfer.
    /// Transfers aren't spending, so the budgets below come out the same.
    private func seedDemoAccounts(groceries: Category, shopping: Category, coffee: Category, firstOfMonth: Date) {
        let context = container.viewContext
        let calendar = Calendar.current
        let now = Date.now

        func account(_ name: String, symbol: String, order: Int64) -> Account {
            let account = Account(context: context)
            account.id = UUID()
            account.name = name
            account.symbol = symbol
            account.order = order
            account.dateCreated = now
            return account
        }

        let card = account(DemoLocale.text("Card"), symbol: "creditcard", order: 5)
        let cash = account(DemoLocale.text("Cash"), symbol: "banknote", order: 6)
        let savings = account(DemoLocale.text("Savings"), symbol: "building.columns", order: 0)
        // More than fit across the screen, so Balances shows its cards scrolling. The ones in credit come first, then the card and cash.
        let checking = account(DemoLocale.text("Checking"), symbol: "building.2", order: 1)
        let emergency = account(DemoLocale.text("Emergency Fund"), symbol: "umbrella", order: 2)
        let travel = account(DemoLocale.text("Travel"), symbol: "airplane", order: 3)
        let investments = account(DemoLocale.text("Investments"), symbol: "chart.line.uptrend.xyaxis", order: 4)

        // Earlier seeding saved along the way, so the transactions are fetched rather than taken from the inserted objects.
        for transaction in results(for: Transaction.fetchRequest() as NSFetchRequest<Transaction>) {
            if transaction.category == groceries || transaction.category == shopping {
                transaction.account = card
            } else if transaction.category == coffee {
                transaction.account = cash
            }
        }

        let currencyCode = mainCurrency

        for monthsAgo in 0 ... 3 {
            let month = calendar.date(byAdding: .month, value: -monthsAgo, to: firstOfMonth) ?? firstOfMonth
            guard let second = calendar.date(byAdding: .day, value: 1, to: month),
                  let date = calendar.date(bySettingHour: 9, minute: 30, second: 0, of: second),
                  date < now
            else { continue }

            saveTransfer(from: .main, to: .account(savings), amount: DemoLocale.amount(500), currencyCode: currencyCode, date: date, note: "")
        }

        for (target, amount, monthsAgo) in [(checking, 1200.0, 1), (emergency, 1500.0, 2), (emergency, 750.0, 0), (travel, 900.0, 1), (investments, 2500.0, 3), (investments, 1000.0, 0), (card, 800.0, 1), (card, 800.0, 2), (card, 800.0, 3), (cash, 300.0, 3)] {
            let month = calendar.date(byAdding: .month, value: -monthsAgo, to: firstOfMonth) ?? firstOfMonth
            guard let day = calendar.date(byAdding: .day, value: 4, to: month),
                  let date = calendar.date(bySettingHour: 10, minute: 15, second: 0, of: day),
                  date < now
            else { continue }

            saveTransfer(from: .main, to: .account(target), amount: DemoLocale.amount(amount), currencyCode: currencyCode, date: date, note: "")
        }

        // `-demoAccountCurrencies` keeps Travel in euros (and the Japan trip goal in yen, see seedDemoGoals), so the
        // transfers into it above arrive from the main currency. Only when the main currency is something else.
        if ProcessInfo.processInfo.arguments.contains("-demoAccountCurrencies"), currencyCode != "EUR" {
            travel.currencyCode = "EUR"
        }

        // `-demoLongAccountName` gives Checking a name too long for a sheet's header, for screenshots.
        if ProcessInfo.processInfo.arguments.contains("-demoLongAccountName") {
            checking.name = "Everyday Checking at Northside Community Credit Union"
        }

        let morning = min(calendar.date(bySettingHour: 8, minute: 5, second: 0, of: now) ?? now, now.addingTimeInterval(-300))
        saveTransfer(from: .main, to: .account(cash), amount: DemoLocale.amount(100), currencyCode: currencyCode, date: morning, note: DemoLocale.text("ATM"))

        // `-insightsAccount <name>` starts Insights on one account and `-insightsAccount all` on every account.
        // Set here, before any view reads it.
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-insightsAccount"), index + 1 < arguments.count {
            let key = [card, cash, savings, checking, emergency, travel, investments].first { $0.wrappedName == arguments[index + 1] }?.key ?? ""
            UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.set(key, forKey: "insightsAccount")
        }
    }

    /// Goals and debts in every state the Budget tab shows: a trip on track for its deadline and saved into every
    /// month by a repeating transfer, an emergency fund without a deadline, a monthly investing goal halfway through
    /// this month, a reached laptop goal and one marked done; a car loan with a rate and monthly payments, a card
    /// owing a balance, and one paid off. Savings stays an everyday account, to convert. `-demoGoals none` leaves
    /// them all out.
    private func seedDemoGoals(firstOfMonth: Date) {
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-demoGoals"), index + 1 < arguments.count, arguments[index + 1] == "none" {
            return
        }

        let calendar = Calendar.current
        let now = Date.now
        let currencyCode = currencyConverter.mainCurrency

        func date(monthsAgo: Int, day: Int, hour: Int = 9) -> Date? {
            guard let month = calendar.date(byAdding: .month, value: -monthsAgo, to: firstOfMonth),
                  let dayOfMonth = calendar.date(byAdding: .day, value: day - 1, to: month),
                  let date = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: dayOfMonth),
                  date < now
            else { return nil }
            return date
        }

        /// A transfer from Main on `day` of each month, the latest repeating monthly when `repeats`.
        @discardableResult
        func monthly(_ amount: Double, into account: Account, months: [Int], day: Int, repeats: Bool = false) -> [(outgoing: Transaction, incoming: Transaction)] {
            var legs: [(outgoing: Transaction, incoming: Transaction)] = []
            for monthsAgo in months.sorted(by: >) {
                guard let date = date(monthsAgo: monthsAgo, day: day) else { continue }
                let transfer = saveTransfer(from: .main, to: .account(account), amount: DemoLocale.amount(amount), currencyCode: currencyCode, date: date, note: "")
                legs.append(transfer)
            }
            // Both legs of the latest carry the repeat on, as a repeating transfer's do.
            if repeats, let latest = legs.last {
                for leg in [latest.outgoing, latest.incoming] {
                    leg.recurringType = 3
                    leg.recurringCoefficient = 1
                    leg.onceRecurring = true
                }
            }
            return legs
        }

        let deadline = calendar.date(byAdding: .month, value: 7, to: firstOfMonth) ?? now

        let trip = addGoal(named: "Japan trip", symbol: "airplane", target: DemoLocale.amount(3_000), repeatsMonthly: false, deadline: deadline, alreadySaved: DemoLocale.amount(600))
        monthly(300, into: trip, months: [0, 1, 2, 3], day: 2, repeats: true)
        if let flights = date(monthsAgo: 0, day: 1, hour: 18) ?? date(monthsAgo: 1, day: 20, hour: 18) {
            _ = insertTransaction(note: "Flights to Tokyo", category: nil, income: false, amount: DemoLocale.amount(420), currencyCode: currencyCode, account: trip, date: flights)
        }
        SavingsReminders.set(2, for: trip)
        if ProcessInfo.processInfo.arguments.contains("-demoAccountCurrencies"), currencyCode != "JPY" {
            trip.currencyCode = "JPY"
            trip.targetAmount = 450_000
            trip.startingBalance = 90_000
        }

        let emergency = addGoal(named: "Emergency fund", symbol: "umbrella", target: DemoLocale.amount(6_000), repeatsMonthly: false, deadline: nil, alreadySaved: DemoLocale.amount(2_500))
        monthly(250, into: emergency, months: [0, 1, 2, 3], day: 2)

        let investing = addGoal(named: "Investing", symbol: "chart.line.uptrend.xyaxis", target: DemoLocale.amount(300), repeatsMonthly: true, deadline: nil, alreadySaved: DemoLocale.amount(2_100))
        monthly(300, into: investing, months: [1, 2, 3], day: 1)
        if let thisMonth = date(monthsAgo: 0, day: 1, hour: 10) {
            saveTransfer(from: .main, to: .account(investing), amount: DemoLocale.amount(150), currencyCode: currencyCode, date: thisMonth, note: "")
        }

        addGoal(named: "New laptop", symbol: "star", target: DemoLocale.amount(1_200), repeatsMonthly: false, deadline: nil, alreadySaved: DemoLocale.amount(950))

        addGoal(named: "Concert tickets", symbol: "gift", target: DemoLocale.amount(250), repeatsMonthly: false, deadline: nil, alreadySaved: DemoLocale.amount(250))
        // A second reached goal, for the UI test that drags one among those under Done (ReorderUITests).
        if ProcessInfo.processInfo.arguments.contains("-demoSecondReachedGoal") {
            addGoal(named: "Headphones", symbol: "headphones", target: DemoLocale.amount(200), repeatsMonthly: false, deadline: nil, alreadySaved: DemoLocale.amount(200))
        }

        let car = addDebt(named: "Car loan", symbol: "car", owed: DemoLocale.amount(7_480), yearlyRate: 6.9, payment: DemoLocale.amount(310))
        car.targetAmount = DemoLocale.amount(12_000)
        monthly(310, into: car, months: [0, 1, 2], day: 15, repeats: true)
        SavingsReminders.set(15, for: car)

        let visa = addDebt(named: "Visa", symbol: "creditcard", owed: DemoLocale.amount(1_340), yearlyRate: 0, payment: 0)
        if let hotel = date(monthsAgo: 0, day: 1, hour: 21) ?? date(monthsAgo: 1, day: 25, hour: 21) {
            _ = insertTransaction(note: "Hotel", category: nil, income: false, amount: DemoLocale.amount(180), currencyCode: currencyCode, account: visa, date: hotel)
        }

        let phone = addDebt(named: "Phone", symbol: "iphone", owed: 0, yearlyRate: 0, payment: 0)
        phone.targetAmount = DemoLocale.amount(900)

        save()
    }

    /// Budgets sized from the seeded spending so each lands in a known state: overall and Food on track,
    /// Groceries close to its limit, a weekly Coffee budget over, a yearly Shopping budget and an untouched Health budget.
    /// `-demoBudgets none` seeds no budgets; `-demoBudgets over` puts the overall budget over.
    /// Overall and Food roll over from earlier months, and Coffee carries a small overspend from last week.
    private func seedDemoBudgets(food: Category, groceries: Category, coffee: Category, shopping: Category, health: Category) {
        let arguments = ProcessInfo.processInfo.arguments
        let mode = arguments.firstIndex(of: "-demoBudgets").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        guard mode != "none" else { return }

        let context = container.viewContext
        let calendar = Calendar.current
        let now = Date.now
        let today = calendar.startOfDay(for: now)
        let month = calendar.date(from: calendar.dateComponents([.year, .month], from: today)) ?? today
        let year = calendar.date(from: calendar.dateComponents([.year], from: today)) ?? today
        var sundayCalendar = Calendar(identifier: .gregorian)
        sundayCalendar.firstWeekday = 1
        let week = sundayCalendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today

        func spent(_ category: Category?, since start: Date) -> Double {
            let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
            var predicates = [NSPredicate(format: "date >= %@ AND date <= %@ AND income = NO AND transferID == nil", start as CVarArg, now as CVarArg)]
            if let category {
                predicates.append(NSPredicate(format: "category == %@", category))
            }
            request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
            return ((try? context.fetch(request)) ?? []).total(using: currencyConverter).value
        }

        func elapsed(since start: Date, component: Calendar.Component, value: Int) -> Double {
            let end = calendar.date(byAdding: component, value: value, to: start) ?? now
            return max(0.1, now.timeIntervalSince(start) / end.timeIntervalSince(start))
        }

        func rounded(_ value: Double) -> Double {
            let step = DemoLocale.budgetStep
            return max(step, (value / step).rounded(.up) * step)
        }

        let monthElapsed = elapsed(since: month, component: .month, value: 1)

        let overall = MainBudget(context: context)
        overall.startDate = month
        overall.type = 3
        overall.amount = mode == "over" ? rounded(spent(nil, since: month) * 0.85) : rounded(spent(nil, since: month) / monthElapsed * 1.12)
        overall.rolloverEnabled = true
        overall.rolloverAnchor = calendar.date(byAdding: .month, value: -1, to: month)
        overall.rolloverBalance = 0

        @discardableResult
        func budget(_ category: Category, type: Int16, start: Date, amount: Double, order: Int) -> Budget {
            let budget = Budget(context: context)
            budget.id = UUID()
            budget.category = category
            budget.type = type
            budget.startDate = start
            budget.amount = amount
            budget.dateCreated = now.addingTimeInterval(Double(order))
            return budget
        }

        let foodBudget = budget(food, type: 3, start: month, amount: rounded(spent(food, since: month) / monthElapsed * 1.2), order: 0)
        budget(groceries, type: 3, start: month, amount: rounded(spent(groceries, since: month) / 0.92), order: 1)
        foodBudget.rolloverEnabled = true
        foodBudget.rolloverAnchor = calendar.date(byAdding: .month, value: -2, to: month)
        let coffeeBudget = budget(coffee, type: 2, start: week, amount: DemoLocale.amount(max(5, (spent(coffee, since: week) * 0.75 / DemoLocale.amount(1)).rounded())), order: 2)
        coffeeBudget.rolloverEnabled = true
        coffeeBudget.rolloverAnchor = week
        coffeeBudget.rolloverBalance = DemoLocale.amount(-6)
        budget(shopping, type: 4, start: year, amount: rounded(spent(shopping, since: year) / elapsed(since: year, component: .year, value: 1) * 1.3), order: 3)
        if spent(health, since: month) == 0 {
            budget(health, type: 3, start: month, amount: DemoLocale.amount(60), order: 4)
        }
    }
}
#endif

// MARK: - Widgets

extension DataController {
    /// Makes the widget extension read every record fresh. iOS keeps the extension running between timelines,
    /// and its context kept the values it had read, while the app changed them: a widget's net total stayed
    /// wrong after entries were added or edited, until the extension happened to be stopped (support, Dec 3).
    func refreshRecordsForWidget() {
        openStoreMigratedSinceLaunch()

        let context = container.viewContext
        context.performAndWait {
            context.stalenessInterval = 0
            context.refreshAllObjects()
        }
    }

    /// In a widget: opens the store when it couldn't be opened earlier in this process because the app hadn't
    /// migrated it yet. A widget started at the same moment as the app after an update found the file waiting for
    /// its migration, and iOS keeps a widget's process for a long time, so every timeline it built afterwards, the
    /// one the app asks for once it has migrated included, read an empty store: widgets that "stopped syncing" after
    /// updating, with no transactions and no Log button, until the process was ended. Nothing is written here.
    func openStoreMigratedSinceLaunch() {
        guard isAppExtension, !isStoreLoaded, storeActivity == .ready,
              let storeURL = container.persistentStoreDescriptions.first?.url, storeURL.path != "/dev/null",
              !StoreSnapshot.needsMigration(storeAt: storeURL, to: container.managedObjectModel)
        else {
            return
        }

        let open = {
            // Another timeline may have opened it while this one waited.
            guard !self.isStoreLoaded else {
                return
            }

            if let error = self.loadStore() {
                self.storeFailedToLoad(error)
                return
            }

            DataIntegrityLog.breadcrumb("store opened after the app migrated it", persist: true)
            self.storeLoadFailure = nil
        }

        // State here is read and written on the main thread. Timelines are built on a queue of WidgetKit's.
        if Thread.isMainThread {
            open()
        } else {
            DispatchQueue.main.sync(execute: open)
        }
    }

    /// When a widget's figures next change without anything being logged: just after midnight, when a new day,
    /// week, month or year can start. With only "at the end" of a timeline dated now, a month's total could
    /// carry over into the next month until iOS chose to refresh.
    static func nextWidgetRefresh(after date: Date = .now) -> Date {
        let midnight = Calendar.current.nextDate(after: date, matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime)
            ?? date.addingTimeInterval(24 * 60 * 60)
        return midnight.addingTimeInterval(60)
    }
}

/// Reloads the widgets' timelines off the main thread.
///
/// `WidgetCenter.reloadAllTimelines()` does its XPC work on the calling thread, and on a busy device that has
/// blocked the main thread for over 10 seconds (DIME-IOS-92). Calls that come in quick succession, such as a
/// save right after a settings change, are coalesced into one reload.
final class WidgetReloader {
    static let shared = WidgetReloader(
        coalescingDelay: 0.25,
        // An extension's process can end as soon as its work returns, so there it reloads right away, as before.
        synchronous: Bundle.main.bundleURL.pathExtension == "appex"
    ) {
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func reloadAll() {
        shared.reloadAll()
    }

    /// Runs a reload that is waiting now, such as when the app goes to the background.
    static func flush() {
        shared.flush()
    }

    let coalescingDelay: TimeInterval
    private let synchronous: Bool
    private let reload: () -> Void
    private let queue = DispatchQueue(label: "com.rafaelsoh.dime.widget-reload", qos: .utility)
    /// Only touched on `queue`.
    private var pending: DispatchWorkItem?

    init(coalescingDelay: TimeInterval, synchronous: Bool = false, reload: @escaping () -> Void) {
        self.coalescingDelay = coalescingDelay
        self.synchronous = synchronous
        self.reload = reload
    }

    func reloadAll() {
        guard !synchronous else {
            reload()
            return
        }

        queue.async { [self] in
            pending?.cancel()
            let item = DispatchWorkItem { [self] in
                pending = nil
                reload()
            }
            pending = item
            queue.asyncAfter(deadline: .now() + coalescingDelay, execute: item)
        }
    }

    /// Returns at once; the reload still runs off the calling thread.
    func flush() {
        queue.async { [self] in
            guard let item = pending else { return }
            pending = nil
            item.cancel()
            reload()
        }
    }
}

// MARK: - Changing one payment of a repeat

/// Where a transaction stands in a repeat, which decides what changing or deleting it does to the other payments.
enum RepeatRole: Equatable {
    /// Never repeated.
    case none
    /// Logged by a repeat that has moved on, or has ended or been stopped. `next` is its next payment, when there is one.
    case past(next: Date?)
    /// Carries the repeat, with payments after it.
    case repeating
    /// The last payment of one that ends.
    case last

    var hasLaterPayments: Bool { self == .repeating }
    var isPartOfRepeat: Bool { self != .none }
}

/// The sentences that say so, the same on the iPhone, iPad and Mac.
enum RepeatNote {
    static var laterPaymentsChange: String { String(localized: "This payment and later ones change. Past payments stay as they are.") }
    static var laterPaymentsStop: String { String(localized: "Later payments stop. Past payments stay as they are.") }
    static var asks: String { String(localized: "It repeats. Past payments stay as they are.") }
    static var someRepeat: String { String(localized: "Some of these repeat. Past payments stay as they are.") }
    static var repeatsStop: String { String(localized: "Transactions that repeat will stop.") }
    static var repeatsContinue: String { String(localized: "Transactions that repeat will keep going.") }

    static func stillRepeats(next: Date) -> String {
        String(localized: "It still repeats, next on \(CachedFormatter.date(template: "dMMMyyyy").string(from: next)).")
    }

    /// Shown while editing. Nil when there's nothing to say, or when saving asks which payments to change.
    static func editing(_ role: RepeatRole, repeats: Bool, asksOnSave: Bool) -> String? {
        switch role {
        case .none:
            return nil
        case let .past(next):
            // Turning a repeat on here starts a second one beside the first.
            if repeats { return next.map(stillRepeats) }
            return [String(localized: "Only this payment changes."), next.map(stillRepeats)].compactMap { $0 }.joined(separator: " ")
        case .last:
            return repeats ? laterPaymentsChange : String(localized: "Only this payment changes.")
        case .repeating:
            if !repeats { return laterPaymentsStop }
            return asksOnSave ? nil : laterPaymentsChange
        }
    }

    /// Before deleting one.
    static func deleting(_ role: RepeatRole, isTransfer: Bool) -> String {
        let whatGoes: String
        if isTransfer {
            whatGoes = String(localized: "Both of its accounts lose it. This action cannot be undone.")
            if role == .repeating { return whatGoes + " " + laterPaymentsStop }
        } else {
            switch role {
            case .none: return String(localized: "This action cannot be undone.")
            case .repeating: return asks
            case .past, .last: whatGoes = String(localized: "Only this payment is deleted.")
            }
        }
        if case let .past(next?) = role { return whatGoes + " " + stillRepeats(next: next) }
        return whatGoes
    }
}

extension Transaction {
    /// `upcoming` is for a row of Upcoming, which stands for the payment after this one.
    func repeatRole(upcoming: Bool = false) -> RepeatRole {
        guard !isGone else { return .none }
        guard recurringType > 0 else { return onceRecurring ? .past(next: nextOfSameRepeat) : .none }
        let start = day ?? date ?? Date.now
        guard let next = recurrenceDate(after: start) else { return .last }
        guard upcoming, wrappedDate <= Date.now else { return .repeating }
        return recurrenceDate(after: next) == nil ? .last : .repeating
    }

    /// The next payment of the repeat that logged this one. Payments aren't tied to each other, so it's found by the
    /// name, account and dates; one that was renamed since isn't, and then nothing is said about it.
    private var nextOfSameRepeat: Date? {
        guard let context = managedObjectContext else { return nil }
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = NSPredicate(format: "%K > 0", #keyPath(Transaction.recurringType))
        for later in (try? context.fetch(request)) ?? [] where later != self && !later.isGone {
            guard let day = later.day, isBefore(day, inSeriesOf: later, monthDay: later.recurrenceMonthDay) || isBefore(day, inSeriesOf: later) else { continue }
            return later.wrappedDate > Date.now ? later.wrappedDate : later.recurrenceDate(after: day)
        }
        return nil
    }
}
