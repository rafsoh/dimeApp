import CoreData
import Foundation

/// The engine can write a local store only through this adapter. It exposes no operation that deletes rows.
@available(iOS 17.0, *)
final class LocalSyncStore: @unchecked Sendable {
    typealias Record = LocalSyncRecord
    typealias Ledger = LocalSyncLedger

    let container: NSPersistentContainer

    init(container: NSPersistentContainer) {
        self.container = container
    }

    /// Preparation only. The legacy store remains the active store until a later release can prove cutover.
    static func verifiedShadowCopy(of source: URL, in directory: URL) throws -> URL {
        guard let model = StoreSnapshot.sourceModel(forStoreAt: source),
              let sourceCounts = StoreSnapshot.recordCounts(storeAt: source, model: model), !sourceCounts.isEmpty else {
            throw Ledger.Failure.migrationVerificationFailed
        }

        let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let target = folder.appendingPathComponent("Main.sqlite")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        do {
            try StoreSnapshot.copyWithSQLite(from: source, to: target)
            // Otherwise the read-only count below can't open the copy, and every store with a write-ahead log fails.
            try StoreSnapshot.useRollbackJournal(at: target)
            guard sourceCounts == StoreSnapshot.recordCounts(storeAt: target, model: model),
                  sourceCounts == StoreSnapshot.recordCounts(storeAt: source, model: model) else {
                throw Ledger.Failure.migrationVerificationFailed
            }
            return target
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    struct Reconciliation: Sendable {
        let uploads: [Record]
        let ledger: Ledger
        let ambiguousCount: Int
        /// Rows here that couldn't be encoded, such as a non-finite amount. They aren't uploaded, and nothing
        /// incoming is applied over them.
        var unreadableLocalCount = 0
        /// Incoming records that couldn't be applied. They stay in the inbox for a later pass or build.
        var rejectedIncomingCount = 0
    }

    func reconcile(_ previous: Ledger) throws -> Reconciliation {
        let context = container.newBackgroundContext()
        context.mergePolicy = NSErrorMergePolicy
        context.transactionAuthor = "local-sync-import"

        return try context.performAndWait {
            do {
                try context.setQueryGenerationFrom(.current)
                return try Self.reconcile(previous, in: context)
            } catch {
                context.rollback()
                throw error
            }
        }
    }

    private static func reconcile(_ previous: Ledger, in context: NSManagedObjectContext) throws -> Reconciliation {
        guard let store = context.persistentStoreCoordinator?.persistentStores.first,
              store.type == NSSQLiteStoreType else { throw Ledger.Failure.unsupportedSchema }

        try assignPermanentIDs(in: context)

        var ledger = previous
        var objects: [Record.Key: NSManagedObject] = [:]
        var local: [Record.Key: Record] = [:]
        var ambiguous = Set<Record.Key>()
        // Ambiguous or unreadable here: neither uploaded nor overwritten.
        var held = Set<Record.Key>()
        var unreadableLocal = 0
        var rejectedIncoming = 0

        // One row that can't be encoded used to stop the whole pass, and with it sync for every other record.
        for kind in Record.Kind.allCases {
            let request = NSFetchRequest<NSManagedObject>(entityName: kind.rawValue)
            request.fetchBatchSize = 256
            for object in try context.fetch(request) {
                let key: Record.Key
                do {
                    key = try Self.key(for: object)
                } catch {
                    unreadableLocal += 1
                    continue
                }

                if objects[key] != nil {
                    ambiguous.insert(key)
                    held.insert(key)
                }
                objects[key] = object

                do {
                    local[key] = try encode(object, key: key)
                } catch {
                    unreadableLocal += 1
                    held.insert(key)
                }
            }
        }

        // Accounts and categories have no outgoing links. A later record can resolve links to them even
        // if it arrived in an earlier CloudKit batch. A missing/ambiguous link is held in the inbox.
        let kinds = Record.Kind.allCases
        let incoming = Dictionary(grouping: ledger.inbox.values, by: { $0.record.key.kind })
        for kind in kinds {
            for copy in incoming[kind, default: []] {
                let key = copy.record.key
                guard !held.contains(key) else { continue }

                switch ledger.action(for: copy, local: local[key]) {
                case .acknowledge:
                    ledger.acknowledge(copy)
                case .apply(let record):
                    guard record.links.values.allSatisfy({ objects[$0] != nil && !held.contains($0) }) else { continue }

                    do {
                        guard let object = try apply(record, existing: objects[key], linked: objects, in: context) else { continue }
                        objects[key] = object
                        local[key] = record
                        ledger.acknowledge(copy)
                    } catch {
                        // `apply` changes nothing until the whole record has been read, so the row is as it was.
                        rejectedIncoming += 1
                    }
                case .hold:
                    break
                }
            }
        }

        if context.hasChanges { try context.save() }

        let uploads = local.values.filter { record in
            !held.contains(record.key) && record.links.values.allSatisfy { !held.contains($0) } && ledger.shouldUpload(record)
        }
        var reconciliation = Reconciliation(uploads: uploads, ledger: ledger, ambiguousCount: ambiguous.count)
        reconciliation.unreadableLocalCount = unreadableLocal
        reconciliation.rejectedIncomingCount = rejectedIncoming
        return reconciliation
    }

    /// Rows from before ids existed would be keyed by an id derived from their object URI, which a restore or a
    /// rebuilt store doesn't keep. They're given that same derived id for good, so a row already uploaded under it
    /// keeps its key. This only adds ids; it changes nothing else.
    private static func assignPermanentIDs(in context: NSManagedObjectContext) throws {
        for kind in Record.Kind.allCases where kind != .mainBudget {
            guard let entity = NSEntityDescription.entity(forEntityName: kind.rawValue, in: context),
                  entity.attributesByName["id"]?.attributeType == .UUIDAttributeType
            else {
                continue
            }

            let request = NSFetchRequest<NSManagedObject>(entityName: kind.rawValue)
            request.predicate = NSPredicate(format: "id == nil")

            for object in try context.fetch(request) where !object.objectID.isTemporaryID {
                object.setValue(legacyID(for: object) as NSUUID, forKey: "id")
            }
        }
    }

    private static func legacyID(for object: NSManagedObject) -> UUID {
        SyncIdentity.derived("dime:legacy:\(object.objectID.uriRepresentation().absoluteString)")
    }

    private static func key(for object: NSManagedObject) throws -> Record.Key {
        guard let name = object.entity.name, let kind = Record.Kind(rawValue: name) else { throw Ledger.Failure.unsupportedSchema }
        if kind == .mainBudget { return Record.Key(kind: .mainBudget, id: Record.Key.mainBudgetID) }
        guard object.entity.attributesByName["id"]?.attributeType == .UUIDAttributeType,
              !object.objectID.isTemporaryID else { throw Ledger.Failure.inconsistentIdentity }
        let id = (object.value(forKey: "id") as? UUID) ?? legacyID(for: object)
        return Record.Key(kind: kind, id: id)
    }

    private static func encode(_ object: NSManagedObject, key: Record.Key) throws -> Record {
        var attributes: [String: Record.Value] = [:]
        var links: [String: Record.Key] = [:]
        for (name, attribute) in object.entity.attributesByName where name != "id" {
            if let value = object.value(forKey: name) {
                attributes[name] = try encode(value, as: attribute.attributeType)
            }
        }
        for (name, relationship) in object.entity.relationshipsByName where owns(relationship, entity: object.entity) {
            if let related = object.value(forKey: name) as? NSManagedObject {
                links[name] = try Self.key(for: related)
            }
        }
        return Record(key: key, attributes: attributes, links: links)
    }

    // Budget.category owns the one-to-one link. Encoding both directions would make both rows wait for the other.
    private static func owns(_ relationship: NSRelationshipDescription, entity: NSEntityDescription) -> Bool {
        !relationship.isToMany && !(entity.name == Record.Kind.category.rawValue && relationship.name == "budget")
    }

    private static func encode(_ value: Any, as type: NSAttributeType) throws -> Record.Value {
        switch (type, value) {
        case (.stringAttributeType, let value as String): return .string(value)
        case (.doubleAttributeType, let value as NSNumber) where value.doubleValue.isFinite: return .number(value.doubleValue)
        case (.integer16AttributeType, let value as NSNumber), (.integer64AttributeType, let value as NSNumber): return .integer(value.int64Value)
        case (.booleanAttributeType, let value as NSNumber): return .boolean(value.boolValue)
        case (.dateAttributeType, let value as Date): return .date(value)
        case (.UUIDAttributeType, let value as UUID): return .uuid(value)
        default: throw Ledger.Failure.unsupportedSchema
        }
    }

    private static func decode(_ value: Record.Value, as type: NSAttributeType) throws -> Any {
        switch (type, value) {
        case (.stringAttributeType, .string(let value)): return value
        case (.doubleAttributeType, .number(let value)) where value.isFinite: return NSNumber(value: value)
        case (.integer16AttributeType, .integer(let value)) where Int16(exactly: value) != nil: return NSNumber(value: value)
        case (.integer64AttributeType, .integer(let value)): return NSNumber(value: value)
        case (.booleanAttributeType, .boolean(let value)): return NSNumber(value: value)
        case (.dateAttributeType, .date(let value)): return value
        case (.UUIDAttributeType, .uuid(let value)): return value as NSUUID
        default: throw Ledger.Failure.invalidRecord
        }
    }

    /// Returns nil when a one-to-one link would displace an unrelated object (two budgets for one category).
    private static func apply(_ record: Record, existing: NSManagedObject?, linked: [Record.Key: NSManagedObject], in context: NSManagedObjectContext) throws -> NSManagedObject? {
        guard record.format == Record.version,
              let entity = NSEntityDescription.entity(forEntityName: record.key.kind.rawValue, in: context),
              record.attributes.keys.allSatisfy({ $0 != "id" && entity.attributesByName[$0] != nil }),
              record.links.allSatisfy({ name, key in
                  guard let relationship = entity.relationshipsByName[name], owns(relationship, entity: entity) else { return false }
                  return relationship.destinationEntity?.name == key.kind.rawValue
              }) else { throw Ledger.Failure.invalidRecord }

        for (name, key) in record.links {
            if let inverse = entity.relationshipsByName[name]?.inverseRelationship, !inverse.isToMany,
               let other = linked[key]?.value(forKey: inverse.name) as? NSManagedObject, other != existing {
                return nil
            }
        }

        // Read the whole record before changing anything, so one that fails leaves the row as it was. A missing
        // field is one the sender had no value for, so it's cleared here, whatever its type: optional Booleans
        // such as `income` and `green` have no default and are often unset.
        var values: [(name: String, value: Any?)] = []
        for (name, attribute) in entity.attributesByName where name != "id" {
            if let value = record.attributes[name] {
                let decoded = try decode(value, as: attribute.attributeType)
                values.append((name: name, value: decoded))
            } else if attribute.isOptional {
                values.append((name: name, value: nil))
            } else {
                throw Ledger.Failure.invalidRecord
            }
        }

        let object = existing ?? NSEntityDescription.insertNewObject(forEntityName: record.key.kind.rawValue, into: context)
        if existing == nil, record.key.kind != .mainBudget { object.setValue(record.key.id as NSUUID, forKey: "id") }
        for (name, value) in values {
            object.setValue(value, forKey: name)
        }
        for (name, relationship) in entity.relationshipsByName where owns(relationship, entity: entity) {
            object.setValue(record.links[name].flatMap { linked[$0] }, forKey: name)
        }
        return object
    }
}
