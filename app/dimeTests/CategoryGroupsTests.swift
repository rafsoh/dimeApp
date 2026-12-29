//
//  CategoryGroupsTests.swift
//  dimeTests
//
//  The rules in docs/category-groups.md: groups only add data, a category is in one group, groups are never empty,
//  reading never writes, and the list order old versions see stays sensible.
//

import CoreData
@testable import dime
import XCTest

final class CategoryGroupsTests: XCTestCase {
    private var context: NSManagedObjectContext!
    private var editor: CategoryGroupEditor { CategoryGroupEditor(context: context) }

    override func setUpWithError() throws {
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: DataController.shared.container.managedObjectModel)
        try coordinator.addPersistentStore(ofType: NSInMemoryStoreType, configurationName: nil, at: nil)
        context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
    }

    override func tearDownWithError() throws {
        context = nil
    }

    // MARK: - Fixtures

    private let start = Date(timeIntervalSinceReferenceDate: 700_000_000)

    @discardableResult
    private func category(_ name: String, order: Int64, income: Bool = false, id: UUID = UUID(), created: Date? = nil) -> dime.Category {
        let category = Category(context: context)
        category.id = id
        category.name = name
        category.emoji = "🙂"
        category.colour = "#EC7A58"
        category.income = income
        category.order = order
        category.dateCreated = created ?? start.addingTimeInterval(Double(order))
        return category
    }

    @discardableResult
    private func transaction(_ category: dime.Category?, _ amount: Double, daysAgo: Double = 0) -> Transaction {
        let transaction = Transaction(context: context)
        transaction.id = UUID()
        transaction.amount = amount
        transaction.note = "Row"
        transaction.date = start.addingTimeInterval(-daysAgo * 86_400)
        transaction.income = category?.income ?? false
        transaction.category = category
        return transaction
    }

    private func names(_ resolved: CategoryGroups.Resolved) -> [String] {
        resolved.rows.map { row in
            switch row {
            case let .group(group, members): return "[\(group.wrappedName): \(members.map(\.wrappedName).joined(separator: ","))]"
            case let .category(category): return category.wrappedName
            }
        }
    }

    private func resolved(income: Bool = false) -> CategoryGroups.Resolved {
        CategoryGroups.resolve(in: context, income: income)
    }

    private func standardCategories() -> (food: dime.Category, groceries: dime.Category, transport: dime.Category, coffee: dime.Category, shopping: dime.Category) {
        (category("Food", order: 0), category("Groceries", order: 1), category("Transport", order: 2), category("Coffee", order: 3), category("Shopping", order: 4))
    }

    /// Puts a category in a group as a synced record would, whatever other groups say.
    private func list(_ id: UUID?, in group: CategoryGroup, added: Date) {
        let membership = GroupMembership(context: context)
        membership.id = UUID(); membership.categoryID = id; membership.dateAdded = added; membership.group = group
    }

    private func listed(_ group: CategoryGroup) -> Set<UUID> {
        Set(CategoryGroups.memberships(in: context).filter { $0.group == group }.compactMap(\.categoryID))
    }

    // MARK: - Making and the list

    func testMakingAGroupPutsItWhereItsFirstCategoryWasWithMembersTogether() throws {
        let c = standardCategories()
        _ = try editor.makeGroup(name: "Food & drink", colour: nil, categories: [c.food, c.coffee, c.groceries])

        XCTAssertEqual(names(resolved()), ["[Food & drink: Food,Groceries,Coffee]", "Transport", "Shopping"])
        // Older versions sort by Category.order alone: they see the members together.
        let flat = try context.fetch(NSFetchRequest<dime.Category>(entityName: "Category")).sorted { $0.order < $1.order }.map(\.wrappedName)
        XCTAssertEqual(flat, ["Food", "Groceries", "Coffee", "Transport", "Shopping"])
    }

    func testAGroupNeedsACategoryAndAName() {
        let c = standardCategories()
        XCTAssertThrowsError(try editor.makeGroup(name: "Empty", colour: nil, categories: [])) {
            XCTAssertEqual($0 as? CategoryGroupEditor.EditError, .noCategories)
        }
        XCTAssertThrowsError(try editor.makeGroup(name: "  ", colour: nil, categories: [c.food])) {
            XCTAssertEqual($0 as? CategoryGroupEditor.EditError, .missingName)
        }
    }

    func testExpenseAndIncomeCategoriesCantShareAGroup() {
        let food = category("Food", order: 0)
        let salary = category("Salary", order: 0, income: true)
        XCTAssertThrowsError(try editor.makeGroup(name: "Mixed", colour: nil, categories: [food, salary])) {
            XCTAssertEqual($0 as? CategoryGroupEditor.EditError, .mixedTypes)
        }
    }

    func testNoGroupsMeansTheListIsExactlyTheCategories() {
        _ = standardCategories()
        XCTAssertFalse(resolved().hasGroups)
        XCTAssertEqual(names(resolved()), ["Food", "Groceries", "Transport", "Coffee", "Shopping"])
    }

    func testTiesInOrderSortTheSameWhateverTheFetchOrder() {
        let a = category("A", order: 5, id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, created: start)
        let b = category("B", order: 5, id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, created: start)
        let forward = CategoryGroups.resolve(groups: [], categories: [a, b], memberships: [])
        let backward = CategoryGroups.resolve(groups: [], categories: [b, a], memberships: [])
        XCTAssertEqual(names(forward), ["B", "A"])
        XCTAssertEqual(names(backward), ["B", "A"])
    }

    func testANewCategoryMadeWithLastPlusOneLandsAtTheEnd() throws {
        let c = standardCategories()
        _ = try editor.makeGroup(name: "Food & drink", colour: nil, categories: [c.food, c.coffee])
        category("Gifts", order: 5)
        XCTAssertEqual(names(resolved()).last, "Gifts")
    }

    // MARK: - One group per category

    func testPickingACategoryFromAnotherGroupMovesIt() throws {
        let c = standardCategories()
        let (first, _) = try editor.makeGroup(name: "One", colour: nil, categories: [c.food, c.groceries])
        let (second, _) = try editor.makeGroup(name: "Two", colour: nil, categories: [c.groceries, c.coffee])

        let r = resolved()
        XCTAssertEqual(r.members(of: first), [c.food])
        XCTAssertEqual(Set(r.members(of: second)), [c.groceries, c.coffee])
        XCTAssertFalse(listed(first).contains(c.groceries.id!))
    }

    func testMovingAGroupsLastCategoryRemovesThatGroup() throws {
        let c = standardCategories()
        let (first, _) = try editor.makeGroup(name: "One", colour: nil, categories: [c.food])
        let (second, _) = try editor.makeGroup(name: "Two", colour: nil, categories: [c.coffee])
        // isDeleted only stays true for objects that were saved.
        try context.save()

        XCTAssertEqual(editor.groupEmptied(byTaking: c.food), first)
        let outcome = try editor.move(c.food, to: second)

        XCTAssertEqual(outcome.removedGroupNames, ["One"])
        XCTAssertTrue(first.isDeleted)
        XCTAssertEqual(Set(resolved().members(of: second)), [c.food, c.coffee])
    }

    func testACategoryListedByTwoGroupsBelongsToTheLatestMoveOnEveryDevice() {
        let shared = category("Coffee", order: 0)
        let first = CategoryGroup(context: context)
        first.id = UUID(); first.name = "First"; first.dateCreated = start
        let second = CategoryGroup(context: context)
        second.id = UUID(); second.name = "Second"; second.dateCreated = start.addingTimeInterval(60)
        // Moved into the older group last.
        list(shared.id, in: second, added: start.addingTimeInterval(100))
        list(shared.id, in: first, added: start.addingTimeInterval(200))

        let memberships = CategoryGroups.memberships(in: context)
        for groups in [[first, second], [second, first]] {
            for order in [memberships, Array(memberships.reversed())] {
                let r = CategoryGroups.resolve(groups: groups, categories: [shared], memberships: order)
                XCTAssertEqual(r.group(of: shared), first)
                XCTAssertEqual(r.members(of: second), [])
                XCTAssertFalse(r.isVisible(second))
            }
        }
    }

    func testMovesAtTheSameMomentStillAgreeOnEveryDevice() {
        let id = UUID(), a = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, b = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let claims = [CategoryGroups.Claim(group: "A", categoryID: id, dateAdded: start, id: a), CategoryGroups.Claim(group: "B", categoryID: id, dateAdded: start, id: b),
                      CategoryGroups.Claim(group: "C", categoryID: id, dateAdded: nil, id: nil)]
        XCTAssertEqual(CategoryGroups.owners(claims), [id: "A"])
        XCTAssertEqual(CategoryGroups.owners(claims.reversed()), [id: "A"])
    }

    func testIdsOfTheOtherTypeAreIgnored() {
        let salary = category("Salary", order: 0, income: true)
        let group = CategoryGroup(context: context)
        group.id = UUID(); group.name = "Food"; group.income = false
        list(salary.id, in: group, added: start)
        let r = CategoryGroups.resolve(groups: [group], categories: [salary], memberships: CategoryGroups.memberships(in: context))
        XCTAssertNil(r.group(of: salary))
        XCTAssertFalse(r.isVisible(group))
    }

    func testAClaimThatCantCountNeverTakesACategory() {
        let coffee = category("Coffee", order: 0)
        let group = CategoryGroup(context: context), wrongType = CategoryGroup(context: context)
        group.id = UUID(); wrongType.id = UUID(); wrongType.income = true
        list(coffee.id, in: group, added: start)
        list(coffee.id, in: wrongType, added: start.addingTimeInterval(60))
        XCTAssertEqual(CategoryGroups.resolve(in: context).group(of: coffee), group)
    }

    func testMovingACategoryBackCountsAsTheLatestMove() throws {
        let c = standardCategories()
        let (first, _) = try editor.makeGroup(name: "One", colour: nil, categories: [c.food, c.coffee])
        let (second, _) = try editor.makeGroup(name: "Two", colour: nil, categories: [c.shopping])
        // The second lists it from an older move that lost.
        list(c.coffee.id, in: second, added: start)
        _ = try editor.move(c.coffee, to: second)
        let record = CategoryGroups.memberships(in: context).first { $0.categoryID == c.coffee.id && $0.group == second }
        XCTAssertGreaterThan(try XCTUnwrap(record?.dateAdded), start)
        XCTAssertEqual(resolved().group(of: c.coffee), second)
        XCTAssertEqual(resolved().members(of: first), [c.food])
    }

    // MARK: - Never empty

    func testTheLastCategoryCantBeTakenOut() throws {
        let c = standardCategories()
        let (group, _) = try editor.makeGroup(name: "One", colour: nil, categories: [c.food, c.coffee])

        try editor.remove(c.food, from: group)
        XCTAssertEqual(resolved().members(of: group), [c.coffee])
        XCTAssertThrowsError(try editor.remove(c.coffee, from: group)) {
            XCTAssertEqual($0 as? CategoryGroupEditor.EditError, .lastCategory)
        }
        XCTAssertThrowsError(try editor.setMembers([], of: group))
        XCTAssertEqual(resolved().members(of: group), [c.coffee])
    }

    func testATakenOutCategoryLandsRightAfterTheGroup() throws {
        let c = standardCategories()
        let (group, _) = try editor.makeGroup(name: "One", colour: nil, categories: [c.food, c.groceries, c.coffee])
        try editor.remove(c.groceries, from: group)
        XCTAssertEqual(names(resolved()), ["[One: Food,Coffee]", "Groceries", "Transport", "Shopping"])
    }

    func testDeletingTheLastCategoryRemovesTheGroupOnlyWhenThePersonDoesIt() throws {
        let c = standardCategories()
        let (group, _) = try editor.makeGroup(name: "One", colour: nil, categories: [c.food])
        try context.save()

        // A delete the app makes by itself (say, a repeated starter category) leaves the group, hidden.
        context.delete(c.food)
        XCTAssertFalse(group.isDeleted)
        XCTAssertFalse(resolved().isVisible(group))
        context.rollback()

        let outcome = editor.categoryWillBeDeleted(c.food)
        XCTAssertEqual(outcome.removedGroupNames, ["One"])
        XCTAssertTrue(group.isDeleted)
    }

    // MARK: - Sync

    func testAGroupArrivingBeforeItsCategoriesIsHiddenNotDeleted() throws {
        let later = UUID()
        let group = CategoryGroup(context: context)
        group.id = UUID(); group.name = "Early"; group.dateCreated = start
        list(later, in: group, added: start)
        try context.save()

        XCTAssertFalse(resolved().isVisible(group))
        XCTAssertFalse(group.isDeleted)
        XCTAssertFalse(context.hasChanges, "Reading must never write")

        let arrived = category("Coffee", order: 0, id: later)
        XCTAssertEqual(resolved().members(of: group), [arrived])
    }

    func testEditingAGroupKeepsMembersThatHaventArrivedYet() throws {
        let c = standardCategories()
        let pending = UUID()
        let (group, _) = try editor.makeGroup(name: "One", colour: nil, categories: [c.food, c.coffee])
        list(pending, in: group, added: start)

        _ = try editor.add([c.shopping], to: group)
        try editor.remove(c.coffee, from: group)
        try editor.rename(group, to: "Renamed")

        let ids = listed(group)
        XCTAssertTrue(ids.contains(pending))
        XCTAssertTrue(ids.contains(c.shopping.id!))
        XCTAssertFalse(ids.contains(c.coffee.id!))
    }

    /// A second context on the same store, standing in for changes that iCloud imports from another device.
    private func otherDevice() -> NSManagedObjectContext {
        let other = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        other.persistentStoreCoordinator = context.persistentStoreCoordinator
        other.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
        return other
    }

    func testTwoDevicesEditingOneGroupKeepEveryCategoryAndTransaction() throws {
        let c = standardCategories()
        for category in [c.food, c.coffee, c.groceries, c.shopping] { transaction(category, 5) }
        let (group, _) = try editor.makeGroup(name: "One", colour: nil, categories: [c.food, c.coffee])
        try context.save()
        context.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy

        let other = otherDevice()
        let theirs = try XCTUnwrap(other.existingObject(with: group.objectID) as? CategoryGroup)
        let theirShopping = try XCTUnwrap(other.existingObject(with: c.shopping.objectID) as? dime.Category)
        _ = try CategoryGroupEditor(context: other).add([theirShopping], to: theirs)
        _ = try editor.add([c.groceries], to: group)
        try other.save()
        try context.save()
        context.refreshAllObjects()

        // Each addition is its own record, so both stay.
        XCTAssertEqual(Set(resolved().members(of: group)), [c.food, c.coffee, c.groceries, c.shopping])
        XCTAssertEqual(resolved().flattenedCategories.count, 5)
        XCTAssertEqual(Set(resolved().flattenedCategories).count, 5)
        XCTAssertEqual(try context.count(for: NSFetchRequest<Transaction>(entityName: "Transaction")), 4)
    }

    func testTwoDevicesAddingAndTakingOutBothCount() throws {
        let c = standardCategories()
        let (group, _) = try editor.makeGroup(name: "One", colour: nil, categories: [c.food, c.coffee])
        try context.save()
        context.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy

        let other = otherDevice()
        let theirs = try XCTUnwrap(other.existingObject(with: group.objectID) as? CategoryGroup)
        try CategoryGroupEditor(context: other).remove(try XCTUnwrap(other.existingObject(with: c.coffee.objectID) as? dime.Category), from: theirs)
        _ = try editor.add([c.groceries], to: group)
        try other.save()
        try context.save()
        context.refreshAllObjects()

        XCTAssertEqual(Set(resolved().members(of: group)), [c.food, c.groceries])
        XCTAssertNil(resolved().group(of: c.coffee))
    }

    func testTwoDevicesAddingTheSameCategoryShowItOnceAndTakeItOutOnce() throws {
        let c = standardCategories()
        let (group, _) = try editor.makeGroup(name: "One", colour: nil, categories: [c.food, c.coffee])
        list(c.coffee.id, in: group, added: start)
        XCTAssertEqual(resolved().members(of: group), [c.food, c.coffee])
        try editor.remove(c.coffee, from: group)
        XCTAssertEqual(resolved().members(of: group), [c.food])
        XCTAssertEqual(listed(group), [try XCTUnwrap(c.food.id)])
    }

    func testAGroupUngroupedOnAnotherDeviceLeavesItsCategories() throws {
        let c = standardCategories()
        let (group, _) = try editor.makeGroup(name: "One", colour: nil, categories: [c.food, c.coffee])
        _ = editor.makeBudget(for: group, amount: 100, type: 3, startDate: start, accountScope: nil)
        try context.save()

        let other = otherDevice()
        CategoryGroupEditor(context: other).ungroup(try XCTUnwrap(other.existingObject(with: group.objectID) as? CategoryGroup))
        try other.save()
        context.reset()

        XCTAssertFalse(resolved().hasGroups)
        XCTAssertEqual(resolved().flattenedCategories.count, 5)
        XCTAssertEqual(try context.count(for: NSFetchRequest<GroupBudget>(entityName: "GroupBudget")), 0)
    }

    /// A budget can arrive without its group, or outlive it. It shows nowhere, and so counts nothing.
    func testABudgetWithoutItsGroupIsNotShown() throws {
        _ = standardCategories()
        let budget = GroupBudget(context: context)
        budget.id = UUID(); budget.amount = 100; budget.type = 3; budget.startDate = start
        try context.save()

        XCTAssertTrue(DataController.shared.visibleGroupBudgets(in: context).isEmpty)
        XCTAssertFalse(context.hasChanges)
        XCTAssertFalse(budget.isDeleted)
    }

    // MARK: - Dragging in an unfolded list

    /// "a", "G" for a group, and ".x" for a category in the group above.
    private func lines(_ text: String) -> [CategoryGroups.ListRow<String>] {
        var group = ""
        return text.split(separator: " ").map { part in
            if part.hasPrefix(".") { return .member(String(part.dropFirst()), of: group) }
            guard part.uppercased() == part else { return .category(String(part)) }
            group = String(part)
            return .group(group)
        }
    }

    private func text(_ rows: [CategoryGroups.ListRow<String>]) -> String {
        rows.map { row in
            switch row {
            case let .category(id), let .group(id): return id
            case let .member(id, _): return "." + id
            }
        }.joined(separator: " ")
    }

    private func moved(_ list: String, _ source: Int, _ destination: Int) -> String {
        text(CategoryGroups.moving(lines(list), from: source, to: destination))
    }

    func testDraggingACategoryInAnUnfoldedList() {
        //          0 1 2  3  4 5 6
        let list = "a G .b .c d H .e"
        XCTAssertEqual(moved(list, 0, 2), "G .a .b .c d H .e", "Under a group's name is inside it")
        XCTAssertEqual(moved(list, 0, 3), "G .b .a .c d H .e", "Between a group's categories is inside it")
        XCTAssertEqual(moved(list, 0, 4), "G .b .c a d H .e", "After a group's last category stays outside")
        XCTAssertEqual(moved(list, 2, 4), "a G .c .b d H .e", "A group's own category can be its last")
        XCTAssertEqual(moved(list, 3, 1), "a c G .b d H .e", "Above the group's name is outside")
        XCTAssertEqual(moved(list, 2, 5), "a G .c d b H .e")
        XCTAssertEqual(moved(list, 2, 6), "a G .c d H .b .e", "Straight into another group")
        XCTAssertEqual(moved(list, 6, 1), "a e G .b .c d H", "The last one out leaves the name for the caller to ask about")
        XCTAssertEqual(moved(list, 4, 4), list)
        XCTAssertEqual(moved(list, 4, 5), list)
        XCTAssertEqual(moved(list, 9, 0), list)
    }

    func testDraggingAGroupBringsItsCategoriesAndNeverNests() {
        let list = "a G .b .c d H .e"
        XCTAssertEqual(moved(list, 1, 0), "G .b .c a d H .e")
        XCTAssertEqual(moved(list, 1, 5), "a d G .b .c H .e")
        XCTAssertEqual(moved(list, 1, 6), "a d H .e G .b .c", "Dropped inside another group, it lands after it")
        XCTAssertEqual(moved(list, 1, 7), "a d H .e G .b .c")
        XCTAssertEqual(moved(list, 5, 2), "a G .b .c H .e d")
        for destination in 1 ... 4 { XCTAssertEqual(moved(list, 1, destination), list, "Dropped on itself") }
    }

    func testEveryDragKeepsEveryCategoryOnceAndGroupsTogether() {
        let list = lines("a G .b .c d H .e I .f .g")
        for source in list.indices {
            for destination in 0 ... list.count {
                let result = CategoryGroups.moving(list, from: source, to: destination)
                XCTAssertEqual(result.compactMap(\.category).sorted(), ["a", "b", "c", "d", "e", "f", "g"])
                var current: String?
                for row in result {
                    switch row {
                    case let .group(id): current = id
                    case .category: current = nil
                    case let .member(_, group): XCTAssertEqual(group, current, "\(source) to \(destination)")
                    }
                }
            }
        }
    }

    func testTheDropLineSitsWhereTheRowLands() {
        let rows: [CategoryGroups.ListRow<Int>] = [.group(1), .member(10, of: 1), .member(11, of: 1), .category(20), .category(21)]

        // Into the group, and just past its last category.
        XCTAssertEqual(CategoryGroups.dropLine(rows, from: 4, to: 2)?.gap, 2)
        XCTAssertEqual(CategoryGroups.dropLine(rows, from: 4, to: 2)?.isInGroup, true)
        XCTAssertEqual(CategoryGroups.dropLine(rows, from: 4, to: 3)?.gap, 3)
        XCTAssertEqual(CategoryGroups.dropLine(rows, from: 4, to: 3)?.isInGroup, false)
        // Out of the group, to the end.
        XCTAssertEqual(CategoryGroups.dropLine(rows, from: 1, to: 5)?.gap, 5)
        XCTAssertEqual(CategoryGroups.dropLine(rows, from: 1, to: 5)?.isInGroup, false)
        // A whole group, below the next category.
        XCTAssertEqual(CategoryGroups.dropLine(rows, from: 0, to: 4)?.gap, 4)
        // Nowhere new.
        XCTAssertNil(CategoryGroups.dropLine(rows, from: 3, to: 3))
        XCTAssertNil(CategoryGroups.dropLine(rows, from: 3, to: 4))
        XCTAssertNil(CategoryGroups.dropLine(rows, from: 0, to: 2))
    }

    func testMoveUpAndDownStepOverWholeGroups() {
        let list = lines("a G .b .c d")
        XCTAssertEqual(CategoryGroups.stepping(list, at: 0, by: 1).map(text), "G .b .c a d")
        XCTAssertEqual(CategoryGroups.stepping(list, at: 1, by: 1).map(text), "a d G .b .c")
        XCTAssertEqual(CategoryGroups.stepping(list, at: 2, by: 1).map(text), "a G .c .b d")
        XCTAssertNil(CategoryGroups.stepping(list, at: 2, by: -1), "A group's first category doesn't leave it")
        XCTAssertNil(CategoryGroups.stepping(list, at: 3, by: 1))
        XCTAssertNil(CategoryGroups.stepping(list, at: 0, by: -1))
        XCTAssertNil(CategoryGroups.stepping(list, at: 4, by: 1))
    }

    func testReadingNeverWrites() throws {
        let c = standardCategories()
        _ = try editor.makeGroup(name: "One", colour: nil, categories: [c.food, c.coffee])
        try context.save()
        _ = resolved()
        _ = resolved(income: true)
        _ = CategoryGroups.resolve(in: context)
        XCTAssertFalse(context.hasChanges)
    }

    // MARK: - Groups only add

    /// Every value of every object that a group operation must not touch.
    private func snapshot() throws -> [String: [String: String]] {
        var result: [String: [String: String]] = [:]
        for entity in ["Transaction", "Account", "Budget", "MainBudget", "TemplateTransaction", "Category"] {
            let objects = try context.fetch(NSFetchRequest<NSManagedObject>(entityName: entity))
            for object in objects {
                var values: [String: String] = [:]
                for (name, _) in object.entity.attributesByName where !(entity == "Category" && name == "order") {
                    // A UUID or Date is compared by value: NSUUID's description includes its address.
                    let value = object.value(forKey: name)
                    values[name] = (value as? UUID)?.uuidString ?? (value as? Date).map { String($0.timeIntervalSinceReferenceDate) } ?? String(describing: value)
                }
                for (name, relationship) in object.entity.relationshipsByName {
                    let value = object.value(forKey: name)
                    if relationship.isToMany {
                        let ids = ((value as? Set<NSManagedObject>) ?? []).map { $0.objectID.uriRepresentation().absoluteString }.sorted()
                        values[name] = ids.joined(separator: ",")
                    } else {
                        values[name] = (value as? NSManagedObject)?.objectID.uriRepresentation().absoluteString ?? "nil"
                    }
                }
                result[object.objectID.uriRepresentation().absoluteString] = values
            }
        }
        return result
    }

    func testEveryGroupOperationLeavesEverythingElseAlone() throws {
        let c = standardCategories()
        let salary = category("Salary", order: 0, income: true)
        for (index, category) in [c.food, c.groceries, c.transport, c.coffee, c.shopping, salary].enumerated() {
            transaction(category, Double(index) + 0.5)
            transaction(category, 12.34, daysAgo: 3)
        }
        transaction(nil, 9.99)
        let budget = Budget(context: context)
        budget.id = UUID(); budget.amount = 200; budget.category = c.food; budget.startDate = start
        let account = Account(context: context)
        account.id = UUID(); account.name = "Main"; account.startingBalance = 100
        let template = TemplateTransaction(context: context)
        template.id = UUID(); template.amount = 3; template.category = c.coffee
        try context.save()
        let before = try snapshot()

        let (group, _) = try editor.makeGroup(name: "Food & drink", colour: "#F0973C", categories: [c.food, c.coffee])
        try context.save()
        _ = try editor.add([c.groceries, c.shopping], to: group)
        try editor.remove(c.shopping, from: group)
        try editor.rename(group, to: "Eating")
        editor.recolour(group, to: "#5FAF9F")
        let (other, _) = try editor.makeGroup(name: "Other", colour: nil, categories: [c.transport])
        try context.save()
        _ = try editor.move(c.transport, to: group)
        XCTAssertTrue(other.isDeleted)
        _ = editor.makeBudget(for: group, amount: 500, type: 3, startDate: start, accountScope: nil)
        try context.save()
        editor.reorder(Array(resolved().rows.reversed()))
        try context.save()
        context.delete(group.budget!)
        editor.ungroup(group)
        try context.save()

        XCTAssertEqual(try snapshot(), before)
        XCTAssertEqual(try context.count(for: NSFetchRequest<CategoryGroup>(entityName: "CategoryGroup")), 0)
        XCTAssertEqual(try context.count(for: NSFetchRequest<GroupBudget>(entityName: "GroupBudget")), 0)
        XCTAssertEqual(try context.count(for: NSFetchRequest<GroupMembership>(entityName: "GroupMembership")), 0)
    }

    func testUngroupKeepsCategoriesWhereTheGroupWas() throws {
        let c = standardCategories()
        let (group, _) = try editor.makeGroup(name: "One", colour: nil, categories: [c.transport, c.shopping])
        let before = resolved().flattenedCategories
        editor.ungroup(group)
        XCTAssertEqual(resolved().flattenedCategories, before)
        XCTAssertFalse(resolved().hasGroups)
    }

    func testUngroupRemovesOnlyTheGroupsOwnBudget() throws {
        let c = standardCategories()
        let foodBudget = Budget(context: context)
        foodBudget.id = UUID(); foodBudget.amount = 100; foodBudget.category = c.food
        let (group, _) = try editor.makeGroup(name: "One", colour: nil, categories: [c.food, c.coffee])
        let groupBudget = editor.makeBudget(for: group, amount: 300, type: 3, startDate: start, accountScope: nil)
        try context.save()

        editor.ungroup(group)
        try context.save()

        XCTAssertTrue(groupBudget.isDeleted || groupBudget.managedObjectContext == nil)
        XCTAssertFalse(foodBudget.isDeleted)
        XCTAssertEqual(foodBudget.category, c.food)
    }

    // MARK: - Reorder

    func testReorderMovesAGroupWithItsMembers() throws {
        let c = standardCategories()
        _ = try editor.makeGroup(name: "One", colour: nil, categories: [c.food, c.groceries])
        var rows = resolved().rows
        let group = rows.removeFirst()
        rows.append(group)
        editor.reorder(rows)
        XCTAssertEqual(names(resolved()), ["Transport", "Coffee", "Shopping", "[One: Food,Groceries]"])
        let flat = try context.fetch(NSFetchRequest<dime.Category>(entityName: "Category")).sorted { $0.order < $1.order }.map(\.wrappedName)
        XCTAssertEqual(flat, ["Transport", "Coffee", "Shopping", "Food", "Groceries"])
    }

    func testAnOlderVersionsReorderOnlyMovesTheGroupToItsFirstMember() throws {
        let c = standardCategories()
        _ = try editor.makeGroup(name: "One", colour: nil, categories: [c.food, c.groceries])
        // 3.2 drags Food to the end: the members are apart in Category.order.
        c.food.order = 10
        XCTAssertEqual(names(resolved()), ["[One: Groceries,Food]", "Transport", "Coffee", "Shopping"])
    }

    // MARK: - Totals

    func testAGroupsTransactionsAreItsMembersAndEachIsCountedOnce() throws {
        let c = standardCategories()
        let rows: [(dime.Category?, Double)] = [(c.food, 10), (c.food, 2.5), (c.coffee, 4.35), (c.groceries, 54.9), (c.shopping, 151.45), (nil, 7)]
        for (category, amount) in rows { transaction(category, amount) }
        let (group, _) = try editor.makeGroup(name: "Food & drink", colour: nil, categories: [c.food, c.coffee, c.groceries])
        try context.save()

        let members = resolved().members(of: group)
        let request = NSFetchRequest<Transaction>(entityName: "Transaction")
        request.predicate = CategoryGroups.transactionPredicate(members: members)
        let groupTotal = try context.fetch(request).reduce(0) { $0 + $1.amount }
        XCTAssertEqual(groupTotal, 10 + 2.5 + 4.35 + 54.9, accuracy: 1e-9)

        // Top-level rows add up to every categorised transaction, each once.
        var topLevel = 0.0
        for row in resolved().rows {
            let request = NSFetchRequest<Transaction>(entityName: "Transaction")
            switch row {
            case let .group(_, members): request.predicate = CategoryGroups.transactionPredicate(members: members)
            case let .category(category): request.predicate = NSPredicate(format: "category == %@", category)
            }
            topLevel += try context.fetch(request).reduce(0) { $0 + $1.amount }
        }
        XCTAssertEqual(topLevel, 10 + 2.5 + 4.35 + 54.9 + 151.45, accuracy: 1e-9)
    }

    /// Two devices can each put a category in a group. Insights still counts its spending once, under one group.
    func testInsightsCountsACategoryListedByTwoGroupsOnce() throws {
        let c = standardCategories()
        let (first, _) = try editor.makeGroup(name: "One", colour: nil, categories: [c.food, c.coffee])
        let (second, _) = try editor.makeGroup(name: "Two", colour: nil, categories: [c.groceries])
        list(c.coffee.id, in: second, added: start)
        let transactions = [transaction(c.food, 10), transaction(c.coffee, 4), transaction(c.groceries, 20), transaction(c.shopping, 30), transaction(nil, 6)]
        try context.save()

        let flat = InsightsCategoryTotal.make(from: transactions)
        let grouped = InsightsCategoryTotal.make(from: transactions, groupedIn: context, income: false)
        XCTAssertEqual(grouped.reduce(0) { $0 + $1.amount }, flat.reduce(0) { $0 + $1.amount }, accuracy: 1e-9)
        XCTAssertEqual(grouped.reduce(0) { $0 + $1.amount }, 70, accuracy: 1e-9)
        XCTAssertEqual(grouped.reduce(0) { $0 + $1.share }, 1, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(grouped.first { $0.slice.group == first }).amount, 14, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(grouped.first { $0.slice.group == second }).amount, 20, accuracy: 1e-9)
    }

    /// Changing or losing a group whose budget rolls over touches no other object.
    func testRolloverAndDeletePathsLeaveEverythingElseAlone() throws {
        let c = standardCategories()
        for category in [c.food, c.coffee, c.shopping] { transaction(category, 12.5) }
        let budget = Budget(context: context)
        budget.id = UUID(); budget.amount = 200; budget.category = c.food; budget.startDate = start
        let (group, _) = try editor.makeGroup(name: "Eating", colour: nil, categories: [c.food, c.coffee])
        let groupBudget = editor.makeBudget(for: group, amount: 100, type: 3, startDate: start, accountScope: nil)
        groupBudget.rolloverEnabled = true
        groupBudget.rolloverAnchor = start.addingTimeInterval(-86_400 * 62)
        try context.save()
        let before = try snapshot()

        try editor.remove(c.coffee, from: group)
        try context.save()
        XCTAssertEqual(try snapshot(), before)

        // The step before a category is deleted: its group goes, and the category and its budget are still as they were.
        _ = editor.categoryWillBeDeleted(c.food)
        try context.save()
        XCTAssertEqual(try snapshot(), before)
        XCTAssertEqual(try context.count(for: NSFetchRequest<GroupBudget>(entityName: "GroupBudget")), 0)
    }

    func testDeletingAGroupedCategoryKeepsWhatEarlierPeriodsLeft() throws {
        let c = standardCategories()
        let calendar = Calendar.current
        let thisMonth = try XCTUnwrap(calendar.dateInterval(of: .month, for: start)).start
        let lastMonth = try XCTUnwrap(calendar.date(byAdding: .month, value: -1, to: thisMonth))
        let (group, _) = try editor.makeGroup(name: "Eating", colour: nil, categories: [c.food, c.coffee])
        transaction(c.coffee, 50).date = lastMonth.addingTimeInterval(86_400)
        let budget = editor.makeBudget(for: group, amount: 100, type: 3, startDate: thisMonth, accountScope: nil)
        budget.rolloverEnabled = true
        budget.rolloverAnchor = lastMonth
        try context.save()

        _ = editor.categoryWillBeDeleted(c.coffee)
        XCTAssertEqual(budget.rolloverBalance, 50, accuracy: 0.001)
        XCTAssertEqual(budget.rolloverAnchor, thisMonth)
        XCTAssertEqual(resolved().members(of: group), [c.food])
    }

    /// A category two groups list only counts in one. Moving or deleting it must not settle the other's rollover as
    /// if it had counted there, whichever group is read first.
    func testRolloverIgnoresACategoryThatCountsInAnotherGroup() throws {
        let c = standardCategories()
        let calendar = Calendar.current
        let thisMonth = try XCTUnwrap(calendar.dateInterval(of: .month, for: start)).start
        let lastMonth = try XCTUnwrap(calendar.date(byAdding: .month, value: -1, to: thisMonth))
        let groups = [try editor.makeGroup(name: "One", colour: nil, categories: [c.food]).group,
                      try editor.makeGroup(name: "Two", colour: nil, categories: [c.shopping]).group]
        let budgets = groups.map { group -> GroupBudget in
            let budget = editor.makeBudget(for: group, amount: 100, type: 3, startDate: thisMonth, accountScope: nil)
            budget.rolloverEnabled = true
            budget.rolloverAnchor = lastMonth
            return budget
        }
        transaction(c.coffee, 50).date = lastMonth.addingTimeInterval(86_400)

        for deletes in [false, true] {
            for (winner, loser) in [(0, 1), (1, 0)] {
                CategoryGroups.memberships(in: context).filter { $0.categoryID == c.coffee.id }.forEach(context.delete)
                list(c.coffee.id, in: groups[winner], added: start.addingTimeInterval(60))
                list(c.coffee.id, in: groups[loser], added: start)
                budgets.forEach { $0.rolloverBalance = 0; $0.rolloverAnchor = lastMonth }
                if deletes {
                    _ = editor.categoryWillBeDeleted(c.coffee)
                } else {
                    let made = try editor.makeGroup(name: "Three", colour: nil, categories: [c.coffee]).group
                    editor.ungroup(made)
                }
                XCTAssertEqual(budgets[winner].rolloverBalance, 50, accuracy: 0.001)
                XCTAssertEqual(budgets[loser].rolloverBalance, 100, accuracy: 0.001)
            }
        }
    }

    func testACategoryTwoDevicesGroupedLeavesBothWhenTakenOut() throws {
        let c = standardCategories()
        let (first, _) = try editor.makeGroup(name: "One", colour: nil, categories: [c.food, c.coffee])
        let (second, _) = try editor.makeGroup(name: "Two", colour: nil, categories: [c.shopping])
        list(c.coffee.id, in: second, added: start)
        XCTAssertEqual(resolved().group(of: c.coffee), first)

        try editor.remove(c.coffee, from: first)
        XCTAssertNil(resolved().group(of: c.coffee))
        XCTAssertEqual(resolved().members(of: second), [c.shopping])
    }

    func testAnEmptyMemberListMatchesNothingNotEverything() throws {
        transaction(category("Food", order: 0), 10)
        let request = NSFetchRequest<Transaction>(entityName: "Transaction")
        request.predicate = CategoryGroups.transactionPredicate(members: [])
        XCTAssertEqual(try context.count(for: request), 0)
    }

    // MARK: - Budgets and export

    func testAGroupBudgetCountsOnlyItsCategoriesAndEachOnce() throws {
        let c = standardCategories()
        let (group, _) = try editor.makeGroup(name: "Eating", colour: nil, categories: [c.food, c.coffee])
        transaction(c.food, 10)
        transaction(c.coffee, 4)
        transaction(c.transport, 50)
        transaction(nil, 7)
        try context.save()

        let members = resolved().members(of: group)
        let request = NSFetchRequest<Transaction>(entityName: "Transaction")
        request.predicate = budgetPredicate(from: start.addingTimeInterval(-86_400 * 30), to: Date.distantFuture, scope: .members(members))
        let amounts = try context.fetch(request).map(\.amount).sorted()
        XCTAssertEqual(amounts, [4, 10])

        // An empty group's scope matches nothing, never everything.
        request.predicate = budgetPredicate(from: .distantPast, to: .distantFuture, scope: .members([]))
        XCTAssertEqual(try context.count(for: request), 0)
    }

    func testExportAddsAGroupColumnOnlyWhenACategoryIsInAGroup() throws {
        let c = standardCategories()
        let lunch = transaction(c.food, 12)
        let ride = transaction(c.transport, 8)
        try context.save()

        let plain = ExportCSV.text(for: [lunch, ride], mainCurrency: "USD")
        XCTAssertEqual(plain.components(separatedBy: "\n").first, "Date,Note,Amount,Category,Type,Currency,Account")

        _ = try editor.makeGroup(name: "Eating, out", colour: nil, categories: [c.food, c.coffee])
        try context.save()
        let grouped = ExportCSV.text(for: [lunch, ride], mainCurrency: "USD")
        let lines = grouped.components(separatedBy: "\n")
        XCTAssertEqual(lines.first, "Date,Note,Amount,Category,Type,Currency,Account,Group")
        XCTAssertTrue(lines.contains { $0.hasSuffix(",\"Eating, out\"") })
        XCTAssertTrue(lines.contains { $0.contains(",Transport,") && $0.hasSuffix(",") })

        // Importing it reads the category from Category, not from Group.
        let table = try XCTUnwrap(CSVTable.parse(grouped))
        let mapping = ColumnMapping.detect(in: table)
        XCTAssertEqual(mapping[.category], 3)
        XCTAssertFalse(mapping.columns.values.contains(7))
    }

    func testAnotherAppsGroupColumnIsStillReadAsTheCategory() throws {
        let text = """
        Date,Amount,Group
        2025-03-01,12.50,Food
        2025-03-02,8.00,Transport

        """
        let table = try XCTUnwrap(CSVTable.parse(text))
        XCTAssertEqual(ColumnMapping.detect(in: table)[.category], 2)
    }

    // Changing a group's categories changes what its budget counted, so the carry so far is kept first.
    func testChangingAGroupLocksItsBudgetsRolloverFirst() throws {
        let c = standardCategories()
        let (group, _) = try editor.makeGroup(name: "Eating", colour: nil, categories: [c.food, c.coffee])
        let budget = editor.makeBudget(for: group, amount: 100, type: 2, startDate: start, accountScope: nil)
        budget.rolloverEnabled = true
        budget.rolloverAnchor = start.addingTimeInterval(-21 * 86_400)
        budget.rolloverBalance = 0
        transaction(c.food, 30, daysAgo: 7)
        transaction(c.coffee, 20, daysAgo: 7)
        transaction(c.transport, 50, daysAgo: 7)
        try context.save()

        _ = try editor.setMembers([c.food], of: group)

        // Three weeks of $100, less the $50 its two categories spent. Transport never counted.
        XCTAssertEqual(budget.rolloverBalance, 250, accuracy: 0.001)
        XCTAssertEqual(budget.rolloverAnchor, start)
    }
}
