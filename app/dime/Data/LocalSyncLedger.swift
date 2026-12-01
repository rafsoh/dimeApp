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
}

/// The last acknowledged CloudKit copy and unapplied incoming records. This file is independent of Core Data.
/// Checkpoints are written atomically. Replaying an import whose save already committed is a no-op.
struct LocalSyncLedger: Codable, Sendable {
    struct ServerCopy: Codable, Equatable, Sendable {
        let record: LocalSyncRecord
        let systemFields: Data
    }

    enum IncomingAction: Equatable {
        case acknowledge
        case apply
        case hold
    }

    let account: String
    var engineState: Data?
    private(set) var confirmed: [String: ServerCopy] = [:]
    private(set) var inbox: [String: ServerCopy] = [:]
    private(set) var detached: [String: LocalSyncRecord]?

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
        inbox[copy.record.key.name] = copy
    }

    func action(for incoming: ServerCopy, local: LocalSyncRecord?) -> IncomingAction {
        let base = confirmed[incoming.record.key.name]?.record
        if local == incoming.record || base == incoming.record { return .acknowledge }
        if local == base { return .apply }
        return .hold
    }

    mutating func acknowledge(_ copy: ServerCopy) {
        let name = copy.record.key.name
        confirmed[name] = copy
        if inbox[name] == copy { inbox.removeValue(forKey: name) }
    }

    func shouldUpload(_ local: LocalSyncRecord) -> Bool {
        inbox[local.key.name] == nil && confirmed[local.key.name]?.record != local
    }

    /// A deleted server record or zone carries no evidence of the person's intent on this device.
    mutating func serverRemoved(_ name: String) {
        confirmed.removeValue(forKey: name)
        if let pending = inbox.removeValue(forKey: name) { preserve(pending.record) }
    }

    mutating func serverZoneRemoved() {
        for pending in inbox.values { preserve(pending.record) }
        confirmed.removeAll()
        inbox.removeAll()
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
