import CloudKit
import CoreData
import Foundation

/// Owns transport for the local-first preview. CloudKit never receives a Core Data coordinator or store URL.
@available(iOS 17.0, *)
actor LocalSyncEngine: CKSyncEngineDelegate {
    private static let zoneID = CKRecordZone.ID(zoneName: "DimeLocalFirstPreview-v1")
    private static let recordType = "DimeLocalRecord"
    private static let payloadKey = "payload"

    private let cloud: CKContainer
    private let store: LocalSyncStore
    private let ledgerURL: URL
    private var engine: CKSyncEngine?
    private var ledger: LocalSyncLedger?
    private var uploads: [String: LocalSyncRecord] = [:]
    private var blocked = false
    private var inFlight = false
    private var anotherPassRequested = false
    private var scheduled: Task<Void, Never>?
    private var fetchError: CKError?
    /// Consecutive passes whose import save collided with another save. Retried a few times before pausing.
    private var saveConflicts = 0
    private static let maximumSaveConflicts = 5
    /// Debug: lift the pause that follows the person deleting Dime's iCloud data.
    private var resumesUploads: Bool

    init(cloud: CKContainer, store: LocalSyncStore, ledgerURL: URL, resumesUploads: Bool = false) {
        self.cloud = cloud
        self.store = store
        self.ledgerURL = ledgerURL
        self.resumesUploads = resumesUploads
    }

    func requestSync() {
        guard !blocked else { return }
        if inFlight {
            anotherPassRequested = true
            return
        }
        scheduled?.cancel()
        scheduled = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            await self?.sync()
        }
    }

    private func sync() async {
        guard !blocked, !inFlight else { return }
        inFlight = true
        defer {
            inFlight = false
            if anotherPassRequested {
                anotherPassRequested = false
                requestSync()
            }
        }

        do {
            let account = try await currentAccount()
            if engine == nil {
                do {
                    var ledger = try LocalSyncLedger.open(at: ledgerURL, account: account)
                    if resumesUploads, ledger.isUploadPaused {
                        ledger.resumeUploads()
                        try ledger.write(to: ledgerURL)
                    }
                    resumesUploads = false
                    let state = try ledger.engineState.map { try JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: $0) }
                    var configuration = CKSyncEngine.Configuration(database: cloud.privateCloudDatabase, stateSerialization: state, delegate: self)
                    configuration.automaticallySync = false
                    self.ledger = ledger
                    engine = CKSyncEngine(configuration)
                } catch {
                    pause(after: error, operation: "open checkpoint")
                    return
                }
            }
            guard let engine, ledger?.account == account, !blocked else { return }

            fetchError = nil
            do {
                try await engine.fetchChanges(.init(scope: .zoneIDs([Self.zoneID])))
            } catch let error as CKError where Self.isMissingZone(error) {
                guard self.engine === engine, var ledger, !blocked else { return }
                Self.zoneGone(from: &ledger, byPerson: error.code == .userDeletedZone)
                try commit(ledger)
            }
            if let fetchError { throw fetchError }
            let accountBeforeSend = try await currentAccount()
            guard accountBeforeSend == account, self.engine === engine, var ledger, !blocked else { return }

            // Records an earlier build couldn't read may be readable by this one.
            if Self.readUnreadable(into: &ledger) {
                try commit(ledger)
            }

            do {
                try reconcile(ledger, using: engine)
                saveConflicts = 0
            } catch let error where Self.isSaveConflict(error) && saveConflicts < Self.maximumSaveConflicts {
                // Another context saved the same rows while this pass read them. The next pass reads them again.
                saveConflicts += 1
                anotherPassRequested = true
                return
            } catch {
                pause(after: error, operation: "reconcile")
                return
            }
            if !uploads.isEmpty { try await engine.sendChanges(.init(scope: .zoneIDs([Self.zoneID]))) }
        } catch {
            report(error, operation: "fetch or send")
        }
    }

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        guard engine === syncEngine, var ledger, !blocked else { return }

        do {
            switch event {
            case .accountChange(let change):
                // Invalidate this session. The next foreground pass must bind to the same account on disk.
                if case .signIn(let user) = change.changeType, user.recordName == ledger.account {
                    return
                }
                discardSession()
            case .didFetchRecordZoneChanges(let changes):
                if changes.zoneID == Self.zoneID, let error = changes.error {
                    if Self.isMissingZone(error) {
                        Self.zoneGone(from: &ledger, byPerson: error.code == .userDeletedZone)
                        try commit(ledger)
                    } else {
                        fetchError = error
                    }
                }
            case .stateUpdate(let update):
                ledger.engineState = try JSONEncoder().encode(update.stateSerialization)
                try commit(ledger)
            case .fetchedRecordZoneChanges(let changes):
                for modification in changes.modifications where modification.record.recordID.zoneID == Self.zoneID {
                    Self.receive(modification.record, into: &ledger)
                }
                for deletion in changes.deletions where deletion.recordID.zoneID == Self.zoneID {
                    ledger.serverRemoved(deletion.recordID.recordName)
                }
                // Store the inbox before accepting any newer CKSyncEngine change token.
                try commit(ledger)
            case .fetchedDatabaseChanges(let changes):
                for deletion in changes.deletions where deletion.zoneID == Self.zoneID {
                    switch deletion.reason {
                    case .encryptedDataReset, .deleted:
                        // The keys were reset, or a device removed the zone: what's here is uploaded again.
                        Self.zoneGone(from: &ledger, byPerson: false)
                    case .purged:
                        Self.zoneGone(from: &ledger, byPerson: true)
                    @unknown default:
                        Self.zoneGone(from: &ledger, byPerson: true)
                    }
                    try commit(ledger)
                }
            case .sentRecordZoneChanges(let changes):
                for record in changes.savedRecords where record.recordID.zoneID == Self.zoneID {
                    do {
                        ledger.acknowledge(try Self.serverCopy(of: record))
                    } catch {
                        report(error, operation: "read saved record")
                    }
                }
                for failure in changes.failedRecordSaves {
                    let id = failure.record.recordID
                    guard id.zoneID == Self.zoneID else { continue }
                    switch failure.error.code {
                    case .serverRecordChanged:
                        if let current = failure.error.serverRecord { Self.receive(current, into: &ledger) }
                    case .zoneNotFound:
                        Self.zoneGone(from: &ledger, byPerson: false)
                    case .userDeletedZone:
                        Self.zoneGone(from: &ledger, byPerson: true)
                    case .unknownItem:
                        ledger.serverRemoved(id.recordName)
                    default:
                        if !CloudSyncStatus.isNetworkError(failure.error) { report(failure.error, operation: "save record") }
                    }
                }
                try commit(ledger)
            case .sentDatabaseChanges(let changes):
                for failure in changes.failedZoneSaves where failure.zone.zoneID == Self.zoneID {
                    if !CloudSyncStatus.isNetworkError(failure.error) { report(failure.error, operation: "save zone") }
                }
            default:
                break
            }
        } catch {
            pause(after: error, operation: "persist event")
        }
    }

    private func reconcile(_ ledger: LocalSyncLedger, using engine: CKSyncEngine) throws {
        let reconciled = try store.reconcile(ledger)
        try commit(reconciled.ledger)
        uploads = Dictionary(uniqueKeysWithValues: reconciled.uploads.map { ($0.key.name, $0) })
        let detached = reconciled.ledger.detached?.count ?? 0
        let unreadableRemote = reconciled.ledger.unreadable?.count ?? 0
        let held = reconciled.ambiguousCount + reconciled.unreadableLocalCount + reconciled.rejectedIncomingCount + unreadableRemote
        if held > 0 || !reconciled.ledger.inbox.isEmpty || detached > 0 || reconciled.ledger.isUploadPaused {
            DataIntegrityLog.breadcrumb("Local-first sync held records", numbers: [
                "unapplied": reconciled.ledger.inbox.count,
                "ambiguousIdentities": reconciled.ambiguousCount,
                "unreadableLocal": reconciled.unreadableLocalCount,
                "rejectedIncoming": reconciled.rejectedIncomingCount,
                "unreadableRemote": unreadableRemote,
                "detachedAfterCloudDeletion": detached
            ], flags: ["uploadsPaused": reconciled.ledger.isUploadPaused])
        }
        if !uploads.isEmpty {
            let zone = CKRecordZone(zoneID: Self.zoneID)
            engine.state.add(pendingDatabaseChanges: [.saveZone(zone)])
            engine.state.add(pendingRecordZoneChanges: uploads.keys.map {
                .saveRecord(CKRecord.ID(recordName: $0, zoneID: Self.zoneID))
            })
        }
    }

    func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        guard engine === syncEngine, !blocked, let account = try? await currentAccount(),
              engine === syncEngine, !blocked, let ledger, ledger.account == account else { return nil }

        // Use freshly reconciled payloads only, even if CKSyncEngine restored other pending operations.
        let pending = syncEngine.state.pendingRecordZoneChanges.filter { context.options.scope.contains($0) }
        let eligible: (CKSyncEngine.PendingRecordZoneChange) -> Bool = { [uploads] change in
            guard case .saveRecord(let id) = change, id.zoneID == Self.zoneID, let local = uploads[id.recordName] else { return false }
            return ledger.shouldUpload(local)
        }
        let stale = pending.filter { !eligible($0) }
        syncEngine.state.remove(pendingRecordZoneChanges: stale)
        let toSend = Array(pending.lazy.filter(eligible).prefix(200))
        guard !toSend.isEmpty else { return nil }

        do {
            let records = try Self.records(for: toSend, uploads: uploads, ledger: ledger)
            return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: toSend) { records[$0] }
        } catch {
            pause(after: error, operation: "encode records")
            return nil
        }
    }

    private static func records(for changes: [CKSyncEngine.PendingRecordZoneChange], uploads: [String: LocalSyncRecord], ledger: LocalSyncLedger) throws -> [CKRecord.ID: CKRecord] {
        var records: [CKRecord.ID: CKRecord] = [:]
        let encoder = JSONEncoder()
        for change in changes {
            guard case .saveRecord(let id) = change, let upload = uploads[id.recordName] else { continue }
            let record: CKRecord
            if let fields = ledger.confirmed[id.recordName]?.systemFields {
                let unarchiver = try NSKeyedUnarchiver(forReadingFrom: fields)
                defer { unarchiver.finishDecoding() }
                unarchiver.requiresSecureCoding = true
                unarchiver.decodingFailurePolicy = .setErrorAndReturn
                guard let known = CKRecord(coder: unarchiver), known.recordID == id, known.recordType == recordType else {
                    throw LocalSyncLedger.Failure.invalidRecord
                }
                record = known
            } else {
                record = CKRecord(recordType: recordType, recordID: id)
            }
            record.encryptedValues[payloadKey] = try encoder.encode(upload) as NSData
            records[id] = record
        }
        return records
    }

    private static func serverCopy(of record: CKRecord) throws -> LocalSyncLedger.ServerCopy {
        try serverCopy(named: record.recordID.recordName, recordType: record.recordType,
                       payload: record.encryptedValues[payloadKey] as? Data, systemFields: systemFields(of: record))
    }

    private static func serverCopy(named name: String, recordType: String, payload: Data?, systemFields: Data) throws -> LocalSyncLedger.ServerCopy {
        guard recordType == Self.recordType,
              let key = LocalSyncRecord.Key(name: name),
              let payload else { throw LocalSyncLedger.Failure.invalidRecord }
        let record = try JSONDecoder().decode(LocalSyncRecord.self, from: payload)
        guard record.key == key, record.format == LocalSyncRecord.version else { throw LocalSyncLedger.Failure.invalidRecord }
        return LocalSyncLedger.ServerCopy(record: record, systemFields: systemFields)
    }

    private static func systemFields(of record: CKRecord) -> Data {
        let archiver = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: archiver)
        return archiver.encodedData
    }

    /// One record that doesn't decode, such as one from a newer build, used to pause sync for everything. It's
    /// kept as it is instead, and this build never uploads over it.
    private static func receive(_ record: CKRecord, into ledger: inout LocalSyncLedger) {
        do {
            ledger.receive(try serverCopy(of: record))
        } catch {
            let copy = LocalSyncLedger.UnreadableCopy(recordType: record.recordType, payload: record.encryptedValues[payloadKey] as? Data,
                                                      systemFields: systemFields(of: record))
            ledger.keepUnreadable(copy, named: record.recordID.recordName)
            DataIntegrityLog.breadcrumb("Local-first sync kept a record it couldn't read", tokens: ["recordType": record.recordType])
        }
    }

    /// True when any record kept as unreadable could be read now.
    private static func readUnreadable(into ledger: inout LocalSyncLedger) -> Bool {
        var changed = false
        for (name, copy) in ledger.unreadable ?? [:] {
            if let readable = try? serverCopy(named: name, recordType: copy.recordType, payload: copy.payload, systemFields: copy.systemFields) {
                ledger.receive(readable)
                changed = true
            }
        }
        return changed
    }

    private static func zoneGone(from ledger: inout LocalSyncLedger, byPerson: Bool) {
        if byPerson {
            ledger.serverZoneDeletedByPerson()
            DataIntegrityLog.breadcrumb("Local-first sync paused uploads: iCloud data deleted in Settings", persist: true)
        } else {
            ledger.serverZoneRemoved()
        }
    }

    private static func isSaveConflict(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == NSCocoaErrorDomain && (error.code == NSManagedObjectMergeError || error.code == NSPersistentStoreSaveConflictsError)
    }

    private func commit(_ ledger: LocalSyncLedger) throws {
        try ledger.write(to: ledgerURL)
        self.ledger = ledger
    }

    private func currentAccount() async throws -> String {
        let record: CKRecord.ID? = try await cloud.userRecordID()
        guard let record else { throw LocalSyncLedger.Failure.accountUnavailable }
        return record.recordName
    }

    private static func isMissingZone(_ error: CKError) -> Bool {
        error.code == .zoneNotFound || error.code == .userDeletedZone
    }

    private func pause(after error: Error, operation: String) {
        blocked = true
        discardSession()
        report(error, operation: operation)
    }

    func discardSession() {
        let previous = engine
        engine = nil
        ledger = nil
        uploads.removeAll()
        if let previous {
            Task { await previous.cancelOperations() }
        }
    }

    private func report(_ error: Error, operation: String) {
        let failure = DataIntegrityLog.failureSummary(for: error)
        DataIntegrityLog.captureOnce(key: "local-sync.\(operation).\(failure.domain).\(failure.code)",
                                     message: "Local-first sync failed", tokens: ["operation": operation], chainOf: error)
    }
}
