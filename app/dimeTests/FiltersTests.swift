//
//  FiltersTests.swift
//  dimeTests
//
//  The Mac Log's stacked filters: ticking categories and groups, amounts, days, and opening one from Insights.
//

import CoreData
import XCTest
@testable import dime

final class FiltersTests: XCTestCase {
    private var context: NSManagedObjectContext!
    private var ids: [NSManagedObjectID] = []

    override func setUpWithError() throws {
        let entity = NSEntityDescription()
        entity.name = "Thing"
        entity.managedObjectClassName = "NSManagedObject"
        let model = NSManagedObjectModel()
        model.entities = [entity]
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        try coordinator.addPersistentStore(ofType: NSInMemoryStoreType, configurationName: nil, at: nil)
        context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        ids = (0 ..< 4).map { _ in NSManagedObject(entity: entity, insertInto: context).objectID }
    }

    private var group: NSManagedObjectID { ids[3] }
    private var members: [NSManagedObjectID] { [ids[0], ids[1]] }

    func testKindsStackAndClearOneByOne() {
        var filters = Filters(accounts: ["main"], categories: [.category(ids[0])], tags: ["japan"], minimum: 5, weekdays: [1])
        XCTAssertTrue(Filters.Kind.allCases.allSatisfy(filters.isSet))
        filters.clear(.amount)
        XCTAssertEqual(filters, Filters(accounts: ["main"], categories: [.category(ids[0])], tags: ["japan"], weekdays: [1]))
        filters.toggle(tag: "work")
        filters.toggle(tag: "japan")
        XCTAssertEqual(filters.tags, ["work"])
        filters.clear(.tags)
        filters.clear(.accounts)
        filters.clear(.categories)
        filters.clear(.weekdays)
        XCTAssertTrue(filters.isEmpty)
    }

    func testAmountsIncludeBothEndsInEitherOrder() {
        var filters = Filters(minimum: 5, maximum: 20)
        XCTAssertTrue(filters.includes(amount: 5))
        XCTAssertTrue(filters.includes(amount: 20.001))
        XCTAssertFalse(filters.includes(amount: 4.99))
        XCTAssertFalse(filters.includes(amount: 20.01))
        filters = Filters(minimum: 20, maximum: 5)
        XCTAssertTrue(filters.includes(amount: 12))
        XCTAssertTrue(Filters(maximum: 5).includes(amount: 0))
        XCTAssertTrue(Filters(minimum: 5).includes(amount: 1_000_000))
    }

    func testEveryDayIsNoFilter() {
        var filters = Filters()
        for day in 1 ... 7 { filters.toggle(weekday: day) }
        XCTAssertTrue(filters.isEmpty)
        filters.toggle(weekday: 1)
        XCTAssertTrue(filters.includes(weekday: 1))
        XCTAssertFalse(filters.includes(weekday: 2))
    }

    func testUntickingOneOfAGroupLeavesTheRest() {
        var filters = Filters()
        filters.toggle(group: group, members: members)
        XCTAssertTrue(filters.isOn(category: ids[0], in: group))
        filters.toggle(category: ids[0], in: group, members: members)
        XCTAssertEqual(filters.categories, [.category(ids[1])])
        filters.toggle(category: ids[0], in: group, members: members)
        XCTAssertEqual(filters.categories, [.group(group)])
        filters.toggle(group: group, members: members)
        XCTAssertTrue(filters.isEmpty)
    }

    func testUncategorisedOfOneSideTurnsOff() {
        var filters = Filters(categories: [.uncategorisedOnly(income: false), .category(ids[2])])
        XCTAssertTrue(filters.isUncategorisedOn)
        filters.toggleUncategorised()
        XCTAssertEqual(filters.categories, [.category(ids[2])])
    }

    func testOpeningAGroupKeepsToWhatWasShown() {
        let filters = Filters(accounts: ["main"], categories: [.category(ids[0]), .category(ids[2])])
        XCTAssertEqual(filters.narrowed(to: .group(group), members: members), Filters(accounts: ["main"], categories: [.category(ids[0])]))
        XCTAssertEqual(filters.narrowed(to: .category(ids[2])).categories, [.category(ids[2])])
        XCTAssertEqual(Filters().narrowed(to: .group(group), members: members).categories, [.group(group)])
    }
}
