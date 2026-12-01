import Foundation

/// The wire representation has its own version. Core Data object IDs and store metadata stay on the device.
struct LocalSyncRecord: Codable, Equatable, Sendable {
    static let version = 1

    enum Kind: String, Codable, CaseIterable, Sendable {
        case account = "Account"
        case category = "Category"
        case transaction = "Transaction"
        case template = "TemplateTransaction"
        case budget = "Budget"
        case mainBudget = "MainBudget"
    }

    struct Key: Codable, Hashable, Sendable {
        static let mainBudgetID = UUID(uuidString: "52DABAB8-5898-4EC7-838A-6226A1C10F18")!

        let kind: Kind
        let id: UUID

        var name: String { "\(kind.rawValue)-\(id.uuidString)" }

        init(kind: Kind, id: UUID) {
            self.kind = kind
            self.id = id
        }

        init?(name: String) {
            guard let separator = name.firstIndex(of: "-"),
                  let kind = Kind(rawValue: String(name[..<separator])),
                  let id = UUID(uuidString: String(name[name.index(after: separator)...])),
                  kind != .mainBudget || id == Self.mainBudgetID else { return nil }
            self.init(kind: kind, id: id)
        }
    }

    enum Value: Codable, Equatable, Sendable {
        case string(String)
        case number(Double)
        case integer(Int64)
        case boolean(Bool)
        case date(Date)
        case uuid(UUID)
    }

    var format = Self.version
    let key: Key
    let attributes: [String: Value]
    let links: [String: Key]

    /// Field by field against the last copy both sides agreed on: a field changed on one side takes that side's
    /// value, so an amount edited on one device and a note on another both survive. Nil when one field was changed
    /// to different values on both sides; that record is held. Without a base, a field missing on one side takes
    /// the other side's value, so neither side clears what only the other knows.
    static func merge(base: LocalSyncRecord?, local: LocalSyncRecord, remote: LocalSyncRecord) -> LocalSyncRecord? {
        guard local.key == remote.key, local.format == remote.format,
              let attributes = mergeFields(base: base?.attributes, local: local.attributes, remote: remote.attributes),
              let links = mergeFields(base: base?.links, local: local.links, remote: remote.links)
        else {
            return nil
        }

        return LocalSyncRecord(key: local.key, attributes: attributes, links: links)
    }

    private static func mergeFields<Field: Equatable>(base: [String: Field]?, local: [String: Field], remote: [String: Field]) -> [String: Field]? {
        var merged: [String: Field] = [:]

        for name in Set(local.keys).union(remote.keys) {
            let mine = local[name]
            let theirs = remote[name]
            let value: Field?

            if mine == theirs {
                value = mine
            } else if let base {
                let agreed = base[name]
                if mine == agreed {
                    value = theirs
                } else if theirs == agreed {
                    value = mine
                } else {
                    return nil
                }
            } else if mine == nil {
                value = theirs
            } else if theirs == nil {
                value = mine
            } else {
                return nil
            }

            if let value {
                merged[name] = value
            }
        }

        return merged
    }
}

/// The last acknowledged CloudKit copy and unapplied incoming records. This file is independent of Core Data.
/// Checkpoints are written atomically. Replaying an import whose save already committed is a no-op.
struct LocalSyncLedger: Codable, Sendable {
    struct ServerCopy: Codable, Equatable, Sendable {
        let record: LocalSyncRecord
        let systemFields: Data
    }

    /// A server record this build couldn't read: a newer format, or a payload that didn't decode. Kept so a later
    /// build can read it, and so this one never overwrites it with an older copy.
    struct UnreadableCopy: Codable, Equatable, Sendable {
        let recordType: String
        let payload: Data?
        let systemFields: Data
    }

    enum IncomingAction: Equatable {
        case acknowledge
        /// Write this record here: the incoming copy, or its merge with this device's changes.
        case apply(LocalSyncRecord)
        case hold
    }

    let account: String
    var engineState: Data?
    private(set) var confirmed: [String: ServerCopy] = [:]
    private(set) var inbox: [String: ServerCopy] = [:]
    private(set) var detached: [String: LocalSyncRecord]?
    // Optional, so checkpoints written before these existed still open.
    private(set) var unreadable: [String: UnreadableCopy]?
    private(set) var uploadsPausedByCloudDeletion: Bool?

    /// The person deleted Dime's data from iCloud. Nothing is uploaded until they turn sync back on; this device's
    /// data stays.
    var isUploadPaused: Bool {
        uploadsPausedByCloudDeletion == true
    }

    init(account: String) {
        self.account = account
    }

    static func open(at url: URL, account: String) throws -> Self {
        do {
            let ledger = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
            guard ledger.account == account else { throw Failure.accountChanged }
            return ledger
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            let ledger = Self(account: account)
            try ledger.write(to: url)
            return ledger
        }
    }

    func write(to url: URL) throws {
        try JSONEncoder().encode(self).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    mutating func receive(_ copy: ServerCopy) {
        let name = copy.record.key.name
        inbox[name] = copy
        // A readable copy is newer than one this build couldn't read.
        unreadable?.removeValue(forKey: name)
    }

    mutating func keepUnreadable(_ copy: UnreadableCopy, named name: String) {
        if unreadable == nil {
            unreadable = [:]
        }

        unreadable?[name] = copy
        // The server has moved past any older copy waiting here, so that one mustn't be applied.
        inbox.removeValue(forKey: name)
    }

    func action(for incoming: ServerCopy, local: LocalSyncRecord?) -> IncomingAction {
        let base = confirmed[incoming.record.key.name]?.record
        if local == incoming.record || base == incoming.record { return .acknowledge }

        guard let local else {
            // Deleted here after both sides agreed on it: deletes aren't synced yet, so it isn't brought back either.
            return base == nil ? .apply(incoming.record) : .hold
        }

        guard let merged = LocalSyncRecord.merge(base: base, local: local, remote: incoming.record) else {
            return .hold
        }

        return .apply(merged)
    }

    mutating func acknowledge(_ copy: ServerCopy) {
        let name = copy.record.key.name
        confirmed[name] = copy
        if inbox[name] == copy { inbox.removeValue(forKey: name) }
    }

    func shouldUpload(_ local: LocalSyncRecord) -> Bool {
        let name = local.key.name
        return !isUploadPaused && inbox[name] == nil && unreadable?[name] == nil && confirmed[name]?.record != local
    }

    /// A deleted server record or zone carries no evidence of the person's intent on this device.
    mutating func serverRemoved(_ name: String) {
        confirmed.removeValue(forKey: name)
        unreadable?.removeValue(forKey: name)
        if let pending = inbox.removeValue(forKey: name) { preserve(pending.record) }
    }

    /// The zone is gone for a reason that isn't the person's choice (never created, reset by the app, or its
    /// encryption keys reset), so everything here is uploaded again.
    mutating func serverZoneRemoved() {
        for pending in inbox.values { preserve(pending.record) }
        confirmed.removeAll()
        inbox.removeAll()
        unreadable = nil
    }

    /// The person deleted Dime's data in Settings › Apple Account › iCloud. Uploading it all again would undo that,
    /// so uploads stop until they choose to sync again. Nothing here is removed.
    mutating func serverZoneDeletedByPerson() {
        serverZoneRemoved()
        uploadsPausedByCloudDeletion = true
    }

    mutating func resumeUploads() {
        uploadsPausedByCloudDeletion = nil
    }

    private mutating func preserve(_ record: LocalSyncRecord) {
        if detached == nil { detached = [:] }
        detached?[record.key.name] = record
    }

    enum Failure: Error {
        case accountChanged
        case accountUnavailable
        case inconsistentIdentity
        case invalidRecord
        case unsupportedSchema
        case migrationVerificationFailed
    }
}
