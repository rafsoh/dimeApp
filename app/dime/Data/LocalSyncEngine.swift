import CloudKit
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

    init(cloud: CKContainer, store: LocalSyncStore, ledgerURL: URL) {
        self.cloud = cloud
        self.store = store
        self.ledgerURL = ledgerURL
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
                    let ledger = try LocalSyncLedger.open(at: ledgerURL, account: account)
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
                ledger.serverZoneRemoved()
                try commit(ledger)
            }
            if let fetchError { throw fetchError }
            let accountBeforeSend = try await currentAccount()
            guard accountBeforeSend == account, self.engine === engine, let ledger, !blocked else { return }

            do {
                try reconcile(ledger, using: engine)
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
                        ledger.serverZoneRemoved()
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
                    ledger.receive(try Self.serverCopy(of: modification.record))
                }
                for deletion in changes.deletions where deletion.recordID.zoneID == Self.zoneID {
                    ledger.serverRemoved(deletion.recordID.recordName)
                }
                // Store the inbox before accepting any newer CKSyncEngine change token.
                try commit(ledger)
            case .fetchedDatabaseChanges(let changes):
                if changes.deletions.contains(where: { $0.zoneID == Self.zoneID }) {
                    ledger.serverZoneRemoved()
                    try commit(ledger)
                }
            case .sentRecordZoneChanges(let changes):
                for record in changes.savedRecords where record.recordID.zoneID == Self.zoneID {
                    ledger.acknowledge(try Self.serverCopy(of: record))
                }
                for failure in changes.failedRecordSaves {
                    let id = failure.record.recordID
                    guard id.zoneID == Self.zoneID else { continue }
                    switch failure.error.code {
                    case .serverRecordChanged:
                        if let current = failure.error.serverRecord { ledger.receive(try Self.serverCopy(of: current)) }
                    case .zoneNotFound, .userDeletedZone:
                        ledger.serverZoneRemoved()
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
        if reconciled.ambiguousCount > 0 || !reconciled.ledger.inbox.isEmpty || detached > 0 {
            DataIntegrityLog.breadcrumb("Local-first sync held records", numbers: [
                "unapplied": reconciled.ledger.inbox.count,
                "ambiguousIdentities": reconciled.ambiguousCount,
                "detachedAfterCloudDeletion": detached
            ])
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
        guard record.recordType == recordType,
              let key = LocalSyncRecord.Key(name: record.recordID.recordName),
              let data = record.encryptedValues[payloadKey] as? Data else { throw LocalSyncLedger.Failure.invalidRecord }
        let payload = try JSONDecoder().decode(LocalSyncRecord.self, from: data)
        guard payload.key == key, payload.format == LocalSyncRecord.version else { throw LocalSyncLedger.Failure.invalidRecord }
        let archiver = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: archiver)
        return LocalSyncLedger.ServerCopy(record: payload, systemFields: archiver.encodedData)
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
