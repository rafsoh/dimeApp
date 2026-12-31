import CoreData

@objc(Space)
final class Space: NSManagedObject {
    @NSManaged var name: String?
    @NSManaged var createdAt: Date?
}

@objc(SpendCategory)
final class SpendCategory: NSManagedObject {
    @NSManaged var name: String?
    @NSManaged var authorID: String?
    @NSManaged var space: Space?
}

@objc(Entry)
final class Entry: NSManagedObject {
    @NSManaged var id: UUID?
    @NSManaged var number: Int64
    @NSManaged var amount: Double
    @NSManaged var authorID: String?
    @NSManaged var createdAt: Date?
    /// Set by the other person's phone when the entry reaches it. Seeing it come back proves both directions.
    @NSManaged var receivedAt: Date?
    @NSManaged var space: Space?
    @NSManaged var category: SpendCategory?
}

/// The same shape shared spaces would have in Dime: every record points at its space, and an entry also points at a
/// category. Built in code so the test has no model file to keep in step.
enum Model {
    static let shared: NSManagedObjectModel = {
        let space = entity("Space", Space.self)
        let category = entity("SpendCategory", SpendCategory.self)
        let entry = entity("Entry", Entry.self)

        let spaceCategories = toMany("categories", category, .cascadeDeleteRule)
        let spaceEntries = toMany("entries", entry, .cascadeDeleteRule)
        let categoryEntries = toMany("entries", entry, .nullifyDeleteRule)
        let categorySpace = toOne("space", space)
        let entrySpace = toOne("space", space)
        let entryCategory = toOne("category", category)
        pair(spaceCategories, categorySpace)
        pair(spaceEntries, entrySpace)
        pair(categoryEntries, entryCategory)

        space.properties = [
            attribute("name", .stringAttributeType, encrypted: true),
            attribute("createdAt", .dateAttributeType),
            spaceCategories, spaceEntries,
        ]
        category.properties = [
            attribute("name", .stringAttributeType, encrypted: true),
            attribute("authorID", .stringAttributeType),
            categorySpace, categoryEntries,
        ]
        entry.properties = [
            attribute("id", .UUIDAttributeType),
            attribute("number", .integer64AttributeType, default: 0),
            attribute("amount", .doubleAttributeType, default: 0.0, encrypted: true),
            attribute("authorID", .stringAttributeType),
            attribute("createdAt", .dateAttributeType),
            attribute("receivedAt", .dateAttributeType),
            entrySpace, entryCategory,
        ]

        let model = NSManagedObjectModel()
        model.entities = [space, category, entry]
        return model
    }()

    private static func entity(_ name: String, _ type: NSManagedObject.Type) -> NSEntityDescription {
        let entity = NSEntityDescription()
        entity.name = name
        entity.managedObjectClassName = NSStringFromClass(type)
        return entity
    }

    private static func attribute(
        _ name: String, _ type: NSAttributeType, default value: Any? = nil, encrypted: Bool = false
    ) -> NSAttributeDescription {
        let attribute = NSAttributeDescription()
        attribute.name = name
        attribute.attributeType = type
        attribute.defaultValue = value
        attribute.isOptional = true
        attribute.allowsCloudEncryption = encrypted
        return attribute
    }

    private static func toMany(
        _ name: String, _ destination: NSEntityDescription, _ rule: NSDeleteRule
    ) -> NSRelationshipDescription {
        relationship(name, destination, rule, maxCount: 0)
    }

    private static func toOne(_ name: String, _ destination: NSEntityDescription) -> NSRelationshipDescription {
        relationship(name, destination, .nullifyDeleteRule, maxCount: 1)
    }

    private static func relationship(
        _ name: String, _ destination: NSEntityDescription, _ rule: NSDeleteRule, maxCount: Int
    ) -> NSRelationshipDescription {
        let relationship = NSRelationshipDescription()
        relationship.name = name
        relationship.destinationEntity = destination
        relationship.deleteRule = rule
        relationship.minCount = 0
        relationship.maxCount = maxCount
        relationship.isOptional = true
        return relationship
    }

    private static func pair(_ one: NSRelationshipDescription, _ other: NSRelationshipDescription) {
        one.inverseRelationship = other
        other.inverseRelationship = one
    }
}
